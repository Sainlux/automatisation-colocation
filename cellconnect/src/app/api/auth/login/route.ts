import { z } from "zod";
import { api, body, clientIp, sharedRateLimit } from "@/lib/http/api";
import { env } from "@/lib/env";
import { getStore } from "@/lib/db";
import { AppError, unauthorized } from "@/lib/errors";
import { verifyPassword } from "@/lib/auth/crypto";
import { setLocalSession, supabaseServer } from "@/lib/auth/session";
import { audit } from "@/lib/audit";

const schema = z.object({
  email: z.string().trim().toLowerCase().email("Cette adresse e-mail semble incomplète (exemple : prenom@exemple.ch)."),
  password: z.string().min(1, "Saisissez votre mot de passe.").max(200),
});

/**
 * Limites par compte visé, en plus de la limite par IP de api() :
 *  - 5 essais par 15 minutes pour un couple compte + IP ;
 *  - 50 essais par heure pour le compte, toutes IP confondues.
 * Un attaquant depuis une IP ne bloque donc pas la vraie personne depuis son téléphone.
 */
async function checkLoginBudget(email: string, ip: string) {
  const ok = (await sharedRateLimit(`login:${email}:${ip}`, 5, 15 * 60)) && (await sharedRateLimit(`login:${email}`, 50, 3600));
  if (!ok) {
    throw new AppError(429, "rate_limited", "Trop de tentatives pour ce compte. Patientez un quart d'heure, puis réessayez, ou utilisez « Mot de passe oublié ».");
  }
}

export const POST = api(
  async ({ req }) => {
    const { email, password } = await body(req, schema);
    await checkLoginBudget(email, clientIp(req));
    const store = getStore();
    if (env.dataBackend === "supabase") {
      const { data, error } = await (await supabaseServer()).auth.signInWithPassword({ email, password });
      if (error?.code === "email_not_confirmed") throw unauthorized("Ouvrez d'abord le lien de confirmation reçu par e-mail (pensez aux indésirables).");
      if (error || !data.user) throw unauthorized("E-mail ou mot de passe incorrect.");
      await audit(store, { orgId: null, actorId: data.user.id, action: "auth.login", entityType: "profile", entityId: data.user.id });
      return { ok: true };
    }
    const [user] = await store.select("local_users", { where: [["email", "eq", email]] });
    // Vérification systématique (même sans compte) pour limiter l'énumération par timing.
    const ok = await verifyPassword(password, user?.password_hash ?? "scrypt$AAAAAAAAAAAAAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA");
    if (!user || !ok) throw unauthorized("E-mail ou mot de passe incorrect.");
    await setLocalSession(user.id, user.email);
    await audit(store, { orgId: null, actorId: user.id, action: "auth.login", entityType: "profile", entityId: user.id });
    return { ok: true };
  },
  { auth: false, rateLimit: 10 },
);
