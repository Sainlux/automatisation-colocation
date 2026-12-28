import { afterEach, describe, expect, it, vi } from "vitest";
import { randomUUID } from "node:crypto";
import { NextRequest } from "next/server";
import { FakeMailer, makeUser, memoryStore, NOW } from "./helpers";
import { __setStoreForTests } from "@/lib/db";
import { bootstrapAccount } from "@/lib/auth/account";
import { createEvent, modifyOccurrence } from "@/lib/agents/calendar-agent";
import { extendRecurringReminders, processDueReminders, rescheduleUserReminders } from "@/lib/agents/reminder-agent";
import { notify } from "@/lib/agents/notification-agent";
import { processSyncTasks } from "@/lib/worker";
import { purgeExpiredData, retentionPolicy } from "@/lib/retention";
import { setHttpFetch } from "@/lib/integrations/http";
import { exchangeCode } from "@/lib/integrations/oauth";
import * as google from "@/lib/integrations/google-calendar";
import type { LocalStore } from "@/lib/db/local-store";

/** Lot B — rappels, notifications, synchronisation et surveillance. */

// Cookies de requête simulés (next/headers n'existe qu'à l'intérieur d'une requête Next).
const jar = new Map<string, string>();
vi.mock("next/headers", () => ({
  cookies: async () => ({
    get: (name: string) => (jar.has(name) ? { name, value: jar.get(name)! } : undefined),
    getAll: () => [...jar].map(([name, value]) => ({ name, value })),
    set: (name: string, value: string) => void jar.set(name, value),
    delete: (name: string) => void jar.delete(name),
  }),
  headers: async () => new Headers(),
}));

afterEach(() => {
  vi.unstubAllEnvs();
  jar.clear();
  setHttpFetch(null);
});

const tz = "Europe/Zurich";
const DAY = 86400000;

/** Utilisateur connecté (session signée) dans un stockage en mémoire partagé avec les routes. */
async function signedIn(now = NOW) {
  vi.stubEnv("DATA_BACKEND", "local");
  vi.stubEnv("TEST_NOW", now.toISOString());
  const store = memoryStore();
  __setStoreForTests(store);
  const { signSession, SESSION_COOKIE } = await import("@/lib/auth/session");
  const id = randomUUID();
  const email = "responsable@exemple.ch";
  await store.insert("local_users", { id, email, password_hash: "x" });
  await bootstrapAccount(store, { id, email, name: "Responsable" });
  jar.set(SESSION_COOKIE, signSession({ uid: id, email, exp: Math.floor(Date.now() / 1000) + 3600 }));
  const [m] = await store.select("organization_members", { where: [["user_id", "eq", id]] });
  const ctx = { store, userId: id, email, orgId: m.organization_id, orgRole: m.role, timezone: tz, now: () => now, mailer: new FakeMailer() };
  return { store, ctx };
}

const jsonReq = (url: string, method: string, body?: unknown) =>
  new NextRequest(`http://app.test${url}`, {
    method,
    headers: { host: "app.test", origin: "http://app.test", "content-type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });

async function setOffsets(eventId: string, offsets: number[]) {
  const { POST } = await import("@/app/api/reminders/route");
  return POST(jsonReq("/api/reminders", "POST", { eventId, offsets }), { params: Promise.resolve({}) });
}

const scheduledOffsets = async (store: LocalStore, eventId: string) =>
  [...new Set((await store.select("reminders", { where: [["event_id", "eq", eventId], ["status", "eq", "scheduled"]] })).map((r) => r.offset_minutes))].sort((a, b) => a - b);

describe("Rappels choisis pour un événement", () => {
  it("série hebdomadaire avec le choix [60] : exactement [60] après la prolongation et un changement des délais du profil", async () => {
    const { store, ctx } = await signedIn();
    const e = await createEvent(ctx, { title: "Prière", date: "2026-11-12", startTime: "07:00", endTime: "07:30", timezone: tz, recurrenceRule: "FREQ=WEEKLY" });
    expect((await setOffsets(e.id, [60])).status).toBe(200);
    const [me] = await store.select("event_participants", { where: [["event_id", "eq", e.id], ["user_id", "eq", ctx.userId]] });
    expect(me.reminder_offsets).toEqual([60]);

    const later = new Date(NOW.getTime() + 100 * DAY);
    expect(await extendRecurringReminders(store, later)).toBeGreaterThan(0);
    expect(await scheduledOffsets(store, e.id)).toEqual([60]);

    // Les délais par défaut du profil ne remplacent pas un choix propre à l'événement.
    await rescheduleUserReminders(store, ctx.userId, [1440], later);
    expect(await scheduledOffsets(store, e.id)).toEqual([60]);
  });

  it("choix [] (aucun rappel) : la prolongation ne recrée aucun rappel", async () => {
    const { store, ctx } = await signedIn();
    const e = await createEvent(ctx, { title: "Prière", date: "2026-11-12", startTime: "07:00", endTime: "07:30", timezone: tz, recurrenceRule: "FREQ=WEEKLY" });
    expect((await setOffsets(e.id, [])).status).toBe(200);
    expect(await scheduledOffsets(store, e.id)).toEqual([]);
    await extendRecurringReminders(store, new Date(NOW.getTime() + 100 * DAY));
    expect(await scheduledOffsets(store, e.id)).toEqual([]);
  });
});

describe("Rappel d'une séance déplacée", () => {
  it("séance du 24 mars 2027 déplacée de 18h00 à 20h30 : heure et fin de la séance déplacée", async () => {
    const store = memoryStore();
    const mailer = new FakeMailer();
    const u = await makeUser(store, "Responsable", mailer, new Date("2027-03-01T12:00:00Z"));
    const e = await createEvent(u, { title: "Cellule", date: "2027-03-03", startTime: "18:00", endTime: "19:30", timezone: tz, recurrenceRule: "FREQ=WEEKLY" });
    await modifyOccurrence(u, e.id, { occurrenceStart: "2027-03-24T17:00:00.000Z", action: "move", date: "2027-03-24", startTime: "20:30", endTime: "21:00" });
    // 30 min avant 20h30 (19h30 UTC) : seul le dernier rappel dû part.
    expect(await processDueReminders(store, mailer, new Date("2027-03-24T19:05:00Z"))).toBe(1);
    const [n] = await store.select("notifications", { where: [["type", "eq", "reminder"]] });
    expect(n.body).toContain("20h30 – 21h00");
  });
});

describe("E-mail de notification", () => {
  it("contient le lien vers CellConnect et le lien pour ne plus recevoir ces e-mails", async () => {
    vi.stubEnv("APP_URL", "https://cellconnect.test");
    const store = memoryStore();
    const mailer = new FakeMailer();
    const u = await makeUser(store, "Daniel", mailer);
    await notify(store, { userId: u.userId, orgId: u.orgId, type: "reminder", title: "Rappel", body: "Ce soir", data: { eventId: "e1" }, dedupeKey: "m1", email: true }, mailer, NOW);
    expect(mailer.sent).toHaveLength(1);
    expect(mailer.sent[0].text).toContain("Ouvrir dans CellConnect : https://cellconnect.test/evenements/e1");
    expect(mailer.sent[0].text).toContain("Ne plus recevoir ces e-mails : https://cellconnect.test/parametres");
  });
});

describe("Conflit : plage du chevauchement dans le fuseau du destinataire", () => {
  it("événement à Pacific/Chatham, destinataire à Zurich : jour et heure de Zurich", async () => {
    const store = memoryStore();
    const u = await makeUser(store, "Daniel", new FakeMailer());
    await createEvent(u, { title: "Chorale", date: "2027-01-20", startTime: "21:00", endTime: "23:00", timezone: tz });
    // 08h45–10h45 le 21 janvier à Chatham = 20h00–22h00 le 20 janvier à Zurich.
    await createEvent(u, { title: "Appel", date: "2027-01-21", startTime: "08:45", endTime: "10:45", timezone: "Pacific/Chatham" });
    const [n] = await store.select("notifications", { where: [["type", "eq", "conflict_detected"]] });
    expect(n.body).toContain("mercredi 20 janvier 2027, 21h00 – 22h00");
  });
});

describe("Google : événements supprimés", () => {
  const KEY = Buffer.alloc(32, 9).toString("base64");
  const idToken = (email: string) => `x.${Buffer.from(JSON.stringify({ email })).toString("base64url")}.y`;

  it("showDeleted=true et un item status=cancelled annule l'événement importé (même sans dates)", async () => {
    Object.entries({ GOOGLE_CLIENT_ID: "gid", GOOGLE_CLIENT_SECRET: "gsecret", TOKEN_ENCRYPTION_KEY: KEY, APP_URL: "https://cellconnect.test" }).forEach(([k, v]) => vi.stubEnv(k, v));
    let items: unknown[] = [];
    const urls: string[] = [];
    setHttpFetch(async (input) => {
      const url = String(input);
      urls.push(url);
      const json = /oauth2\.googleapis\.com\/token/.test(url)
        ? { access_token: "g-access", refresh_token: "g-refresh", expires_in: 3600, scope: "calendar.events", id_token: idToken("daniel@gmail.com") }
        : { items };
      return new Response(JSON.stringify(json), { status: 200, headers: { "content-type": "application/json" } });
    });
    const store = memoryStore();
    const u = await makeUser(store, "Daniel", new FakeMailer());
    const conn = await exchangeCode(store, "google", "code-123", u.userId, u.orgId);

    items = [{ id: "x1", status: "confirmed", summary: "Dîner", updated: "a", start: { dateTime: "2027-01-20T20:00:00+01:00", timeZone: tz }, end: { dateTime: "2027-01-20T21:00:00+01:00" } }];
    expect((await google.pullEvents(store, conn, NOW)).imported).toBe(1);
    expect(new URL(urls.at(-1)!).searchParams.get("showDeleted")).toBe("true");
    const [imported] = await store.select("events", { where: [["external_uid", "eq", "x1"]] });
    expect(imported.status).toBe("confirmed");

    // Google ne garantit que l'identifiant d'un événement supprimé.
    items = [{ id: "x1", status: "cancelled", updated: "b" }];
    await google.pullEvents(store, conn, NOW);
    const after = (await store.get("events", imported.id))!;
    expect(after.status).toBe("cancelled");
    expect(after.starts_at).toBe(imported.starts_at);
  });
});

describe("Synchronisation manuelle (processSyncTasks avec userId)", () => {
  it("ne traite que les tâches de l'utilisateur, et refuse la connexion d'une autre personne", async () => {
    const store = memoryStore();
    const a = await makeUser(store, "Anna", new FakeMailer());
    const b = await makeUser(store, "Bruno", new FakeMailer());
    const connB = await store.insert("calendar_connections", {
      user_id: b.userId, organization_id: b.orgId, provider: "zoom", status: "active", external_account: null, scopes: [], access_token_enc: null, refresh_token_enc: null,
      token_expires_at: null, calendar_id: null, watch_channel_id: null, watch_resource_id: null, watch_expires_at: null, last_synced_at: null, last_error: null,
    } as never);
    const e = await createEvent(a, { title: "Cellule", date: "2027-01-20", startTime: "20:00", endTime: "21:00", timezone: tz });
    const task = (userId: string, orgId: string) =>
      store.insert("agent_tasks", { user_id: userId, organization_id: orgId, type: "sync.upsert", status: "pending", input: { connectionId: connB.id, eventId: e.id }, output: null, error: null, attempts: 0, run_after: NOW.toISOString(), updated_at: NOW.toISOString() } as never);
    const ta = await task(a.userId, a.orgId);
    const tb = await task(b.userId, b.orgId);
    const r = await processSyncTasks(store, NOW, a.userId);
    expect(r).toEqual({ syncs: 0, errors: 1 });
    expect((await store.get("agent_tasks", ta.id))!.error).toMatch(/indisponible/);
    expect((await store.get("agent_tasks", tb.id))!.attempts).toBe(0);
  });
});

describe("Accueil : imports à vérifier", () => {
  it("6 imports dont le plus ancien est à vérifier : pendingReview = 1", async () => {
    const { store, ctx } = await signedIn();
    for (let i = 0; i < 6; i++) {
      const at = new Date(NOW.getTime() - (6 - i) * 3600000).toISOString();
      await store.insert("extraction_jobs", {
        organization_id: ctx.orgId, user_id: ctx.userId, upload_ids: [], status: i === 0 ? "needs_review" : "completed", step: "done", provider: null, error: null,
        warnings: [], context_notes: null, attempts: 1, created_at: at, updated_at: at, completed_at: at,
      } as never);
    }
    const { GET } = await import("@/app/api/dashboard/route");
    const res = await GET(jsonReq("/api/dashboard", "GET"), { params: Promise.resolve({}) });
    expect(res.status).toBe(200);
    expect((await res.json()).pendingReview).toBe(1);
  });
});

describe("Conservation : notifications non lues", () => {
  it("supprime les notifications non lues de plus de 365 jours, garde les plus récentes", async () => {
    const store = memoryStore();
    const u = await makeUser(store, "Daniel", new FakeMailer());
    const note = (days: number, read: boolean) =>
      store.insert("notifications", {
        user_id: u.userId, organization_id: u.orgId, type: "system", title: "T", body: "B", data: {}, dedupe_key: randomUUID(),
        read_at: read ? NOW.toISOString() : null, created_at: new Date(NOW.getTime() - days * DAY).toISOString(),
      } as never);
    const old = await note(400, false);
    const recentUnread = await note(200, false);
    const oldRead = await note(200, true);
    const report = await purgeExpiredData(store, NOW, retentionPolicy());
    expect(await store.get("notifications", old.id)).toBeFalsy();
    expect(await store.get("notifications", oldRead.id)).toBeFalsy();
    expect(await store.get("notifications", recentUnread.id)).toBeTruthy();
    expect(report.notifications).toBe(2);
  });
});
