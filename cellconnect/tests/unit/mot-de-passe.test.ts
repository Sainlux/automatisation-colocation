import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { randomUUID } from "node:crypto";
import { NextRequest } from "next/server";
import { memoryStore } from "./helpers";
import { __setStoreForTests } from "@/lib/db";
import { hashPassword } from "@/lib/auth/crypto";
import * as account from "@/lib/auth/account";
import { getSessionUser, SESSION_COOKIE, setLocalSession, signReset, verifyReset, passwordPrint } from "@/lib/auth/session";
import { POST as forgot } from "@/app/api/auth/password/forgot/route";
import { POST as resetPassword } from "@/app/api/auth/password/route";
import { GET as confirm } from "@/app/api/auth/confirm/route";
import { POST as login } from "@/app/api/auth/login/route";
import { POST as signup } from "@/app/api/auth/signup/route";

/** Lot C : mot de passe oublié (local et Supabase), révocation des sessions au changement. */

const jar = new Map<string, string>();
vi.mock("next/headers", () => ({
  cookies: async () => ({
    get: (name: string) => (jar.has(name) ? { name, value: jar.get(name)! } : undefined),
    getAll: () => [...jar].map(([name, value]) => ({ name, value })),
    set: (name: string, value: string) => void jar.set(name, value),
    delete: (name: string) => void jar.delete(name),
  }),
}));

// after() n'existe qu'à l'intérieur d'une requête Next : exécuté tout de suite ici.
vi.mock("next/server", async (orig) => ({ ...(await orig<typeof import("next/server")>()), after: (fn: () => unknown) => void fn() }));

// Faux client Supabase (aucun appel réseau).
const sb = {
  signUp: vi.fn(),
  resetPasswordForEmail: vi.fn(async () => ({ data: {}, error: null })),
  verifyOtp: vi.fn(),
  getUser: vi.fn(),
  updateUser: vi.fn(async () => ({ data: {}, error: null })),
  signOut: vi.fn(async () => ({ error: null })),
  signInWithPassword: vi.fn(),
};
vi.mock("@supabase/ssr", () => ({ createServerClient: () => ({ auth: sb }) }));
// Limite de débit partagée (fonction rate_limit_hit) : toujours accordée ici.
vi.mock("@supabase/supabase-js", () => ({ createClient: () => ({ rpc: async () => ({ data: true, error: null }) }) }));
vi.mock("@/lib/auth/account", async (orig) => {
  const m = await orig<typeof import("@/lib/auth/account")>();
  return { ...m, bootstrapAccount: vi.fn(m.bootstrapAccount) };
});

let store: ReturnType<typeof memoryStore>;
beforeEach(() => {
  store = memoryStore();
  __setStoreForTests(store);
  vi.stubEnv("DATA_BACKEND", "local");
  vi.stubEnv("APP_URL", "");
  vi.stubEnv("SMTP_HOST", "");
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.clearAllMocks();
  jar.clear();
});

const nowS = () => Math.floor(Date.now() / 1000);
let ipSeq = 0;
function post(path: string, json: unknown, ip = `10.0.${ipSeq}.${++ipSeq % 250}`) {
  return new NextRequest(`http://app.test${path}`, {
    method: "POST",
    headers: { host: "app.test", origin: "http://app.test", "content-type": "application/json", "x-forwarded-for": ip },
    body: JSON.stringify(json),
  });
}
const noParams = { params: Promise.resolve({}) };

async function localUser(email = `marie-${randomUUID().slice(0, 8)}@exemple.ch`, password = "ancien-mot-de-passe") {
  const id = randomUUID();
  await store.insert("local_users", { id, email, password_hash: await hashPassword(password) });
  await account.bootstrapAccount(store, { id, email, name: "Marie" });
  return { id, email, password };
}

describe("Sessions locales : changer le mot de passe déconnecte tous les appareils", () => {
  it("un cookie émis avant le changement de mot de passe renvoie null", async () => {
    const u = await localUser();
    await setLocalSession(u.id, u.email);
    expect(await getSessionUser()).toMatchObject({ id: u.id });
    await store.update("local_users", u.id, { password_hash: await hashPassword("nouveau-mot-de-passe") });
    expect(await getSessionUser()).toBeNull();
  });
});

describe("Jeton de réinitialisation", () => {
  it("un jeton expiré est refusé", async () => {
    const t = signReset({ uid: "u1", exp: nowS() + 1800, ph: "x" });
    expect(verifyReset(t)).toMatchObject({ uid: "u1" });
    expect(verifyReset(t, nowS() + 1801)).toBeNull();
  });

  it("un jeton de réinitialisation présenté comme cookie cc_session est refusé (et l'inverse)", async () => {
    const u = await localUser();
    const user = (await store.get("local_users", u.id))!;
    jar.set(SESSION_COOKIE, signReset({ uid: u.id, exp: nowS() + 1800, ph: passwordPrint(user.password_hash) }));
    expect(await getSessionUser()).toBeNull();
    await setLocalSession(u.id, u.email);
    expect(verifyReset(jar.get(SESSION_COOKIE))).toBeNull();
  });

  it("un jeton réutilisé après le changement de mot de passe est refusé", async () => {
    const u = await localUser();
    const user = (await store.get("local_users", u.id))!;
    const token = signReset({ uid: u.id, exp: nowS() + 1800, ph: passwordPrint(user.password_hash) });
    expect((await resetPassword(post("/api/auth/password", { token, password: "premier-nouveau-mdp" }), noParams)).status).toBe(200);
    const again = await resetPassword(post("/api/auth/password", { token, password: "second-nouveau-mdp" }), noParams);
    expect(again.status).toBe(400);
  });

  it("refuse un mot de passe de moins de 10 caractères", async () => {
    const res = await resetPassword(post("/api/auth/password", { token: "x.y", password: "court" }), noParams);
    expect(res.status).toBe(400);
  });
});

describe("POST /api/auth/password/forgot", () => {
  it("hors démo, le corps est identique pour un e-mail connu et un e-mail inconnu", async () => {
    vi.stubEnv("APP_URL", "https://cellconnect.exemple.ch");
    const u = await localUser();
    const known = await forgot(post("/api/auth/password/forgot", { email: u.email }), noParams);
    const unknown = await forgot(post("/api/auth/password/forgot", { email: "personne@exemple.ch" }), noParams);
    expect(known.status).toBe(200);
    expect(unknown.status).toBe(200);
    expect(await known.json()).toEqual(await unknown.json());
  });

  it("au-delà de 3 demandes par heure pour une même adresse : refus, sans rien révéler", async () => {
    const email = `limite-${randomUUID().slice(0, 8)}@exemple.ch`;
    for (let i = 0; i < 3; i++) expect((await forgot(post("/api/auth/password/forgot", { email }), noParams)).status).toBe(200);
    expect((await forgot(post("/api/auth/password/forgot", { email }), noParams)).status).toBe(429);
  });

  it("parcours local complet : lien de démo, nouveau mot de passe, connexion", async () => {
    const u = await localUser();
    const res = await forgot(post("/api/auth/password/forgot", { email: u.email }), noParams);
    const out = await res.json();
    expect(out.ok).toBe(true);
    expect(out.demoLink).toContain("/nouveau-mot-de-passe#jeton=");
    const token = decodeURIComponent(out.demoLink.split("#jeton=")[1]);
    const changed = await resetPassword(post("/api/auth/password", { token, password: "tout-nouveau-mdp" }), noParams);
    expect(changed.status).toBe(200);
    expect(await store.select("audit_logs", { where: [["action", "eq", "auth.password_reset"]] })).toHaveLength(1);
    jar.clear();
    expect((await login(post("/api/auth/login", { email: u.email, password: u.password }), noParams)).status).toBe(401);
    expect((await login(post("/api/auth/login", { email: u.email, password: "tout-nouveau-mdp" }), noParams)).status).toBe(200);
    expect(await getSessionUser()).toMatchObject({ id: u.id });
  });

  it("mode Supabase : resetPasswordForEmail vers /nouveau-mot-de-passe, réponse neutre même en cas d'erreur", async () => {
    vi.stubEnv("DATA_BACKEND", "supabase");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "http://sb.test");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_ANON_KEY", "cle-de-test");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "cle-service-de-test");
    sb.resetPasswordForEmail.mockResolvedValueOnce({ data: {}, error: { message: "boom" } } as never);
    const res = await forgot(post("/api/auth/password/forgot", { email: "Paul@Exemple.ch" }), noParams);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true });
    expect(sb.resetPasswordForEmail).toHaveBeenCalledWith("paul@exemple.ch", { redirectTo: "http://localhost:3000/nouveau-mot-de-passe" });
  });
});

describe("Mode Supabase : confirmation et nouveau mot de passe", () => {
  beforeEach(() => {
    vi.stubEnv("DATA_BACKEND", "supabase");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "http://sb.test");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_ANON_KEY", "cle-de-test");
    vi.stubEnv("SUPABASE_SERVICE_ROLE_KEY", "cle-service-de-test");
  });

  it("GET /api/auth/confirm : jeton valide → /nouveau-mot-de-passe, sinon → /mot-de-passe-oublie?expire=1", async () => {
    sb.verifyOtp.mockResolvedValueOnce({ data: {}, error: null });
    const ok = await confirm(new NextRequest("http://app.test/api/auth/confirm?token_hash=abc&type=recovery"), noParams);
    expect(sb.verifyOtp).toHaveBeenCalledWith({ type: "recovery", token_hash: "abc" });
    expect(new URL(ok.headers.get("location")!).pathname).toBe("/nouveau-mot-de-passe");
    sb.verifyOtp.mockResolvedValueOnce({ data: {}, error: { message: "expired" } });
    const ko = await confirm(new NextRequest("http://app.test/api/auth/confirm?token_hash=abc&type=recovery"), noParams);
    const loc = new URL(ko.headers.get("location")!);
    expect(loc.pathname + loc.search).toBe("/mot-de-passe-oublie?expire=1");
    const bad = await confirm(new NextRequest("http://app.test/api/auth/confirm?type=signup"), noParams);
    expect(new URL(bad.headers.get("location")!).search).toBe("?expire=1");
  });

  it("POST /api/auth/password : updateUser puis déconnexion des autres appareils", async () => {
    sb.getUser.mockResolvedValue({ data: { user: { id: randomUUID(), email: "paul@exemple.ch" } }, error: null });
    const res = await resetPassword(post("/api/auth/password", { password: "nouveau-mdp-solide" }), noParams);
    expect(res.status).toBe(200);
    expect(sb.updateUser).toHaveBeenCalledWith({ password: "nouveau-mdp-solide" });
    expect(sb.signOut).toHaveBeenCalledWith({ scope: "others" });
    expect(await store.select("audit_logs", { where: [["action", "eq", "auth.password_reset"]] })).toHaveLength(1);
  });

  it("POST /api/auth/password sans session de récupération : refusé", async () => {
    sb.getUser.mockResolvedValue({ data: { user: null }, error: null });
    expect((await resetPassword(post("/api/auth/password", { password: "nouveau-mdp-solide" }), noParams)).status).toBe(400);
    expect(sb.updateUser).not.toHaveBeenCalled();
  });

  it("inscription avec un e-mail déjà pris (identities vide) : pas de bootstrapAccount, lien de réinitialisation envoyé", async () => {
    sb.signUp.mockResolvedValueOnce({ data: { user: { id: randomUUID(), identities: [] }, session: null }, error: null });
    const res = await signup(post("/api/auth/signup", { name: "Paul Martin", email: "paul@exemple.ch", password: "mot-de-passe-long" }), noParams);
    expect(await res.json()).toEqual({ ok: true, needsEmailConfirmation: true });
    expect(account.bootstrapAccount).not.toHaveBeenCalled();
    expect(sb.resetPasswordForEmail).toHaveBeenCalledWith("paul@exemple.ch", { redirectTo: "http://localhost:3000/nouveau-mot-de-passe" });
  });

  it("connexion : e-mail non confirmé → message explicite", async () => {
    sb.signInWithPassword.mockResolvedValueOnce({ data: { user: null }, error: { code: "email_not_confirmed", message: "x" } });
    const res = await login(post("/api/auth/login", { email: "paul@exemple.ch", password: "peu-importe" }), noParams);
    expect((await res.json()).error.message).toBe("Ouvrez d'abord le lien de confirmation reçu par e-mail (pensez aux indésirables).");
  });
});

describe("Connexion : limite par compte ET par adresse IP", () => {
  it("5 échecs depuis une IP A n'empêchent pas la connexion depuis une IP B", async () => {
    const u = await localUser();
    for (let i = 0; i < 5; i++) expect((await login(post("/api/auth/login", { email: u.email, password: "faux-mot-de-passe" }, "203.0.113.1"), noParams)).status).toBe(401);
    const blocked = await login(post("/api/auth/login", { email: u.email, password: u.password }, "203.0.113.1"), noParams);
    expect(blocked.status).toBe(429);
    expect((await blocked.json()).error.message).toContain("Mot de passe oublié");
    expect((await login(post("/api/auth/login", { email: u.email, password: u.password }, "198.51.100.7"), noParams)).status).toBe(200);
  });

  it("inscription locale avec un e-mail déjà pris : propose « Mot de passe oublié »", async () => {
    const u = await localUser();
    const res = await signup(post("/api/auth/signup", { name: "Marie Bis", email: u.email, password: "mot-de-passe-long" }), noParams);
    expect((await res.json()).error.message).toContain("Connectez-vous ou choisissez « Mot de passe oublié ».");
  });
});
