import { afterAll, afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { NextRequest } from "next/server";
import { __setStoreForTests } from "@/lib/db";
import { GET as cronTick } from "@/app/api/cron/tick/route";

/** /api/cron/tick : appelé par Vercel Cron ou un planificateur externe avec Authorization: Bearer <CRON_SECRET>. */
const dataDir = mkdtempSync(path.join(tmpdir(), "cc-cron-"));
afterAll(() => rmSync(dataDir, { recursive: true, force: true }));

const SECRET = "secret-cron-de-test-1234567890";

function call(authorization?: string, query = "") {
  const headers = new Headers();
  if (authorization !== undefined) headers.set("authorization", authorization);
  return cronTick(new NextRequest(`http://localhost/api/cron/tick${query}`, { headers }));
}

beforeEach(() => {
  vi.stubEnv("DATA_BACKEND", "local");
  vi.stubEnv("DATA_DIR", dataDir);
  vi.stubEnv("CRON_SECRET", SECRET);
  // Nouveau stockage local (fichier dans DATA_DIR) à chaque test.
  __setStoreForTests(null as never);
});
afterEach(() => {
  vi.unstubAllEnvs();
  __setStoreForTests(null as never);
});

describe("/api/cron/tick", () => {
  it("401 si CRON_SECRET est vide, même avec « Bearer  » sans valeur", async () => {
    vi.stubEnv("CRON_SECRET", "");
    for (const auth of [undefined, "", "Bearer ", "Bearer  ", "Bearer undefined"]) {
      const res = await call(auth);
      expect(res.status, `en-tête ${JSON.stringify(auth)}`).toBe(401);
    }
  });

  it("401 sans en-tête ou avec un mauvais secret", async () => {
    for (const auth of [undefined, "", `Bearer ${SECRET}x`, `Bearer ${SECRET.slice(0, -1)}`, SECRET, `bearer ${SECRET}`, `Basic ${SECRET}`]) {
      const res = await call(auth);
      expect(res.status, `en-tête ${JSON.stringify(auth)}`).toBe(401);
    }
    const res = await call(`Bearer mauvais`);
    expect(await res.json()).toMatchObject({ error: { code: "unauthorized" } });
  });

  it("200 avec le bon secret (stockage local vide), avec ou sans ?pull=1", async () => {
    const res = await call(`Bearer ${SECRET}`);
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ pulled: 0 });

    const pulled = await call(`Bearer ${SECRET}`, "?pull=1");
    expect(pulled.status).toBe(200);
    expect(await pulled.json()).toMatchObject({ pulled: 0 });
  });
});

describe("Surveillance", () => {
  it("/api/cron/tick : 500 si une étape du passage a échoué", async () => {
    const { LocalStore } = await import("@/lib/db/local-store");
    const store = new LocalStore(null);
    const select = store.select.bind(store);
    vi.spyOn(store, "select").mockImplementation(((table: string, q: unknown) => (table === "reminders" ? Promise.reject(new Error("base indisponible")) : select(table as never, q as never))) as never);
    __setStoreForTests(store);
    const res = await call(`Bearer ${SECRET}`);
    expect(res.status).toBe(500);
    expect(await res.json()).toMatchObject({ failedSteps: 1 });
  });

  it("/api/health : 503 { ok:false } si un rappel programmé a plus de 30 min de retard, sans donnée personnelle", async () => {
    const { LocalStore } = await import("@/lib/db/local-store");
    const audit = await import("@/lib/audit");
    const logSpy = vi.spyOn(audit, "log");
    const store = new LocalStore(null);
    __setStoreForTests(store);
    const { GET: health } = await import("@/app/api/health/route");
    const probe = () => health(new NextRequest("http://localhost/api/health"));
    expect((await probe()).status).toBe(200);

    await store.insert("reminders", {
      event_id: "e1", organization_id: "o1", user_id: "u1", offset_minutes: 30, occurrence_start: new Date().toISOString(),
      remind_at: new Date(Date.now() - 31 * 60000).toISOString(), status: "scheduled", dedupe_key: "late", sent_at: null,
    });
    const res = await probe();
    expect(res.status).toBe(503);
    expect(await res.json()).toEqual({ ok: false });
    const call = logSpy.mock.calls.find((c) => c[1] === "health_reminders_late");
    expect(call).toBeDefined();
    expect(JSON.stringify(call)).not.toMatch(/u1|e1|o1/);
  });
});
