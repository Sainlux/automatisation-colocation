import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { randomUUID } from "node:crypto";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { NextRequest } from "next/server";
import { FakeMailer, joinOrg, makeUser, memoryStore, NOW } from "./helpers";
import { bootstrapAccount } from "@/lib/auth/account";
import { __setStoreForTests } from "@/lib/db";
import { createEvent, getEventDetails } from "@/lib/agents/calendar-agent";
import { createGroup } from "@/lib/agents/group-agent";
import { acceptInvitationToken, inviteByEmail } from "@/lib/agents/invitation-agent";
import { commitDrafts, runExtractionJob, startExtraction } from "@/lib/agents/orchestrator";
import { OpenAIVisionProvider, TextParserProvider, type ChatClient } from "@/lib/agents/vision-agent";
import { parseFrenchText } from "@/lib/agents/text-parser";
import { expandOccurrences } from "@/lib/agents/conflict-engine";
import { eventsToIcs, icsToExtraction } from "@/lib/ics";
import type { EventRow } from "@/lib/types";
import type { LocalStore } from "@/lib/db/local-store";

/** Lot A — limites serveur et sécurité des données. */

const tz = "Europe/Zurich";
const dataDir = mkdtempSync(path.join(tmpdir(), "cc-arbitrage-"));
afterAll(() => rmSync(dataDir, { recursive: true, force: true }));

// Cookies de requête simulés (next/headers n'existe qu'à l'intérieur d'une requête Next).
const jar = new Map<string, string>();
vi.mock("next/headers", () => ({
  cookies: async () => ({
    get: (name: string) => (jar.has(name) ? { name, value: jar.get(name)! } : undefined),
    getAll: () => [...jar].map(([name, value]) => ({ name, value })),
    set: (name: string, value: string) => void jar.set(name, value),
    delete: (name: string) => void jar.delete(name),
  }),
}));

beforeEach(() => {
  vi.stubEnv("DATA_BACKEND", "local");
  vi.stubEnv("DATA_DIR", dataDir);
});
afterEach(() => {
  vi.unstubAllEnvs();
  jar.clear();
});

/** Ouvre une session web pour un compte local ; sans organisation personnelle si `invited`. */
async function login(store: LocalStore, name: string, invited = false) {
  const { signSession, SESSION_COOKIE } = await import("@/lib/auth/session");
  const id = randomUUID();
  const email = `${name.toLowerCase()}@exemple.ch`;
  await store.insert("local_users", { id, email, password_hash: "x" });
  await bootstrapAccount(store, { id, email, name }, { invited });
  jar.set(SESSION_COOKIE, signSession({ uid: id, email, exp: Math.floor(Date.now() / 1000) + 3600 }));
  return { id, email };
}

const json = (url: string, method: string, body?: unknown) =>
  new NextRequest(url, {
    method,
    headers: { host: "app.test", origin: "http://app.test", "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });

function readyDraft(over: Record<string, unknown> = {}) {
  return {
    key: "k1",
    title: "Prière",
    date: "2027-01-20",
    startTime: "20:00",
    endTime: "21:00",
    timezone: tz,
    location: null,
    meetingUrl: null,
    description: null,
    groupId: null,
    recurrenceRule: null,
    confidence: 1,
    sourceExcerpt: null,
    issues: [],
    yearSuggestion: null,
    confirmed: true,
    ...over,
  };
}

describe("Règles de récurrence", () => {
  it("commitDrafts refuse FREQ=SECONDLY (400)", async () => {
    const store = memoryStore();
    const u = await makeUser(store, "Daniel", new FakeMailer());
    await expect(commitDrafts(u, { drafts: [readyDraft({ recurrenceRule: "FREQ=SECONDLY" })], decisions: [] })).rejects.toMatchObject({ status: 400 });
    expect(await store.select("events", {})).toHaveLength(0);
  });

  it("expandOccurrences borne l'expansion : FREQ=SECONDLY sur 31 jours en moins de 200 ms", () => {
    const from = Date.parse("2027-01-01T00:00:00Z");
    const t0 = performance.now();
    const occ = expandOccurrences(
      { eventId: "e", title: "t", startsAt: "2027-01-01T00:00:00Z", endsAt: "2027-01-01T00:00:01Z", timezone: tz, recurrenceRule: "FREQ=SECONDLY" },
      from,
      from + 31 * 86400000,
    );
    expect(performance.now() - t0).toBeLessThan(200);
    expect(occ.length).toBeLessThanOrEqual(500);
  });
});

describe("iCalendar", () => {
  const base = {
    id: "e1", organization_id: "o", group_id: null, created_by: "u", title: "Culte", description: null, location: null, meeting_url: null,
    starts_at: "2027-01-20T19:00:00.000Z", ends_at: "2027-01-20T20:00:00.000Z", timezone: tz, status: "confirmed", visibility: "private",
    source: "manual", source_job_id: null, external_uid: null, version: 1, created_at: "2026-11-10T00:00:00Z", updated_at: "2026-11-10T00:00:00Z",
  } as unknown as EventRow;

  it("eventsToIcs : un CRLF dans la règle n'injecte aucune propriété", () => {
    const ics = eventsToIcs([{ ...base, recurrence_rule: "FREQ=WEEKLY\r\nATTACH:x" }], "https://app.test");
    expect(ics.split("\r\n").some((l) => l.startsWith("ATTACH"))).toBe(false);
  });

  it.each(["W. Europe Standard Time", '"Europe/Zurich"', "Romance Standard Time"])("TZID=%s : date et heure lues", (tzid) => {
    const text = ["BEGIN:VCALENDAR", "BEGIN:VEVENT", "SUMMARY:Réunion", `DTSTART;TZID=${tzid}:20270120T193000`, `DTEND;TZID=${tzid}:20270120T210000`, "END:VEVENT", "END:VCALENDAR"].join("\r\n");
    const [e] = icsToExtraction(text, tz).events;
    expect(e.date.day).toBe(20);
    expect(e.startTime).toBe("19:30");
    expect(e.endTime).toBe("21:00");
  });
});

describe("Invitations par e-mail", () => {
  it("quota journalier : la 101e adresse du jour donne 429, au plus 100 envois", async () => {
    const store = memoryStore();
    const mailer = new FakeMailer();
    const admin = await makeUser(store, "Admin", mailer);
    const batch = (n: number) => Array.from({ length: 50 }, (_, i) => `p${n}-${i}@exemple.ch`);
    await inviteByEmail(admin, { emails: batch(1) }, "https://app.test");
    await inviteByEmail(admin, { emails: batch(2) }, "https://app.test");
    await expect(inviteByEmail(admin, { emails: ["la-101e@exemple.ch"] }, "https://app.test")).rejects.toMatchObject({ status: 429, message: "Limite de 100 invitations par jour atteinte. Réessayez demain." });
    expect(mailer.sent.length).toBeLessThanOrEqual(100);
  });

  it("responsable de groupe non administrateur : son lien (sans événement) est accepté, rôle membre", async () => {
    const store = memoryStore();
    const mailer = new FakeMailer();
    const admin = await makeUser(store, "Admin", mailer);
    const resp = await joinOrg(admin, await makeUser(store, "Resp", mailer), "group_leader");
    const g = await createGroup(resp, { name: "Cellule Nord", color: "#1d4ed8" });
    await inviteByEmail(resp, { emails: ["nouveau@exemple.ch"], groupId: g.id }, "https://app.test");
    const token = /\/invitation\/([A-Za-z0-9_-]+)/.exec(mailer.sent.at(-1)!.text)![1];
    const id = randomUUID();
    await bootstrapAccount(store, { id, email: "nouveau@exemple.ch", name: "Nouveau" }, { invited: true });
    await acceptInvitationToken({ store, userId: id, email: "nouveau@exemple.ch", mailer, now: () => NOW, timezone: tz }, token, "accepted");
    const [m] = await store.select("organization_members", { where: [["organization_id", "eq", admin.orgId], ["user_id", "eq", id]] });
    expect(m?.role).toBe("member");
    expect(await store.select("group_members", { where: [["group_id", "eq", g.id], ["user_id", "eq", id]] })).toHaveLength(1);
  });

  it("POST /api/invitations n'existe plus (lecture seule)", async () => {
    const mod = await import("@/app/api/invitations/route");
    expect("POST" in mod).toBe(false);
    expect(typeof mod.GET).toBe("function");
  });
});

describe("Analyses : quotas et limites", () => {
  const JPEG = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(5000)]);

  it("31e analyse d'image du jour : le modèle n'est pas appelé, message simple", async () => {
    const store = memoryStore();
    const u = await makeUser(store, "Vision", new FakeMailer());
    let calls = 0;
    const content = JSON.stringify({ events: parseFrenchText("Formation 20 janvier 2027 20h30-22h").events, contextNotes: null, warnings: [] });
    const client: ChatClient = { chat: { completions: { create: async () => (calls++, { choices: [{ message: { content } }] }) } } };
    const providers = [new TextParserProvider(), new OpenAIVisionProvider(client, "m")];
    let last;
    for (let i = 0; i < 31; i++) {
      const job = await startExtraction(u, [{ type: "file", data: JPEG, name: null }]);
      last = await runExtractionJob(store, job.id, { providers, now: () => NOW });
    }
    expect(calls).toBe(30);
    expect(last).toMatchObject({ status: "failed", error: "Limite d'analyses d'images atteinte pour aujourd'hui ; le texte collé reste analysé." });
  });

  it("texte de 60 dates : 50 dates reprises et un avertissement", async () => {
    const store = memoryStore();
    const u = await makeUser(store, "Liste", new FakeMailer());
    const text = Array.from({ length: 60 }, (_, i) => `Réunion ${(i % 28) + 1} ${["février", "mars", "avril"][Math.floor(i / 28)]} 2027 20h-21h`).join("\n");
    const job = await startExtraction(u, [{ type: "text", text }]);
    const done = await runExtractionJob(store, job.id, { now: () => NOW });
    expect(await store.select("extracted_events", { where: [["job_id", "eq", job.id]] })).toHaveLength(50);
    expect(done?.warnings).toContain("Seules les 50 premières dates ont été reprises : importez la suite dans un second message.");
  });
});

describe("Événements", () => {
  it("POST /api/events 00:00 → 00:00 : message clair", async () => {
    const store = memoryStore();
    __setStoreForTests(store);
    await login(store, "Orga");
    const { POST } = await import("@/app/api/events/route");
    const res = await POST(json("http://app.test/api/events", "POST", { title: "Retraite", date: "2027-01-20", startTime: "00:00", endTime: "00:00", timezone: tz }), { params: Promise.resolve({}) });
    expect(res.status).toBe(400);
    expect((await res.json()).error.message).toBe("Un événement qui passe minuit ne peut pas durer plus de 12 h. Pour un week-end ou une retraite, créez une date par jour.");
  });

  it("Mes rappels d'une série quotidienne : seulement ceux de la prochaine date", async () => {
    const store = memoryStore();
    const u = await makeUser(store, "Rappel", new FakeMailer());
    const e = await createEvent(u, { title: "Prière", date: "2026-11-11", startTime: "07:00", endTime: "07:30", timezone: tz, recurrenceRule: "FREQ=DAILY" });
    expect((await store.select("reminders", { where: [["event_id", "eq", e.id]] })).length).toBeGreaterThan(2);
    const { reminders } = await getEventDetails(u, e.id);
    expect(reminders.length).toBeGreaterThan(0);
    expect(new Set(reminders.map((r) => r.occurrence_start)).size).toBe(1);
  });

  /** Organisateur « membre » simple, participant qui refuse les e-mails. */
  async function memberWithEvent() {
    const store = memoryStore();
    __setStoreForTests(store);
    const mailer = new FakeMailer();
    const admin = await makeUser(store, "Admin", mailer);
    const me = await login(store, "Organisateur", true);
    await store.insert("organization_members", { organization_id: admin.orgId, user_id: me.id, role: "member" });
    const orga = { ...admin, userId: me.id, email: me.email, orgRole: "member" as const };
    const other = await joinOrg(admin, await makeUser(store, "Autre", mailer), "member");
    await store.update("profiles", other.userId, { notify_email: false });
    const e = await createEvent(orga, { title: "Partage", date: "2027-01-20", startTime: "20:00", endTime: "21:00", timezone: tz });
    await store.insert("event_participants", { event_id: e.id, organization_id: admin.orgId, user_id: other.userId, role: "participant", status: "accepted", responded_at: null });
    return { store, e, other };
  }

  it("annulation par un organisateur membre : aucune erreur de livraison exposée", async () => {
    const { e } = await memberWithEvent();
    const { DELETE } = await import("@/app/api/events/[id]/route");
    const res = await DELETE(json(`http://app.test/api/events/${e.id}?confirm=true`, "DELETE", { message: "Reportée." }), { params: Promise.resolve({ id: e.id }) });
    expect(res.status).toBe(200);
    const out = await res.json();
    expect(out.deliveries.length).toBeGreaterThan(0);
    expect(JSON.stringify(out)).not.toContain("E-mails désactivés");
    expect(out.deliveries.every((d: { error: unknown }) => d.error === null)).toBe(true);
  });

  it("annulation : ?message= n'est plus lu (seul le corps JSON compte)", async () => {
    const { store, e } = await memberWithEvent();
    const { DELETE } = await import("@/app/api/events/[id]/route");
    const res = await DELETE(json(`http://app.test/api/events/${e.id}?confirm=true&message=${"a".repeat(1001)}`, "DELETE"), { params: Promise.resolve({ id: e.id }) });
    expect(res.status).toBe(200);
    expect((await store.get("events", e.id))?.status).toBe("cancelled");
  });
});

describe("POST /api/push : hôtes des services push connus", () => {
  async function subscribe(endpoint: string) {
    const store = memoryStore();
    __setStoreForTests(store);
    vi.stubEnv("VAPID_PUBLIC_KEY", "cle-publique-de-test");
    vi.stubEnv("VAPID_PRIVATE_KEY", "cle-privee-de-test");
    await login(store, "Push");
    const { POST } = await import("@/app/api/push/route");
    return POST(json("http://app.test/api/push", "POST", { endpoint, keys: { p256dh: "p".repeat(40), auth: "a".repeat(16) } }), { params: Promise.resolve({}) });
  }

  it.each(["https://127.0.0.1/x", "https://evil.example.com/fcm.googleapis.com", "https://fcm.googleapis.com.evil.ch/x", "http://fcm.googleapis.com/x", "pas une adresse"])("%s : 400", async (u) => {
    expect((await subscribe(u)).status).toBe(400);
  });

  it.each(["https://fcm.googleapis.com/fcm/send/x", "https://web.push.apple.com/abc", "https://wns2-par02p.notify.windows.com/w/?token=x", "https://updates.push.services.mozilla.com/wpush/v2/x"])("%s : accepté", async (u) => {
    expect((await subscribe(u)).status).toBe(200);
  });
});
