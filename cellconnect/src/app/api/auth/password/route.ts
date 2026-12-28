import { z } from "zod";
import { api, body } from "@/lib/http/api";
import { env } from "@/lib/env";
import { getStore } from "@/lib/db";
import { log, audit } from "@/lib/audit";
import { AppError, badRequest } from "@/lib/errors";
import { hashPassword } from "@/lib/auth/crypto";
import { samePassword, setLocalSession, supabaseServer, verifyReset } from "@/lib/auth/session";

const MSG = {
  password: "Choisissez un mot de passe d'au moins 10 caractères.",
  expired: "Ce lien n'est plus valable (il dure 30 minutes et ne sert qu'une fois). Demandez un nouveau lien.",
  generic: "Le mot de passe n'a pas pu être changé. Réessayez dans un instant.",
};

const schema = z.object({
  token: z.string().max(2000).optional(),
  password: z.string({ error: MSG.password }).min(10, MSG.password).max(200, "Le mot de passe est trop long (200 caractères maximum)."),
});

/**
 * Nouveau mot de passe après « Mot de passe oublié ».
 *  - local : jeton signé (30 min), à usage unique car lié au mot de passe actuel ;
 *    tous les anciens cookies deviennent invalides.
 *  - Supabase : session de récupération ouverte par /api/auth/confirm ; les autres appareils sont déconnectés.
 */
export const POST = api(
  async ({ req }) => {
    const { token, password } = await body(req, schema);
    const store = getStore();
    if (env.dataBackend === "supabase") {
      const sb = await supabaseServer();
      const { data } = await sb.auth.getUser();
      if (!data.user) throw new AppError(400, "reset_expired", MSG.expired);
      const { error } = await sb.auth.updateUser({ password });
      if (error) {
        log("warn", "password_reset_failed", { code: error.code ?? null, error: error.message });
        throw badRequest(error.code === "weak_password" ? MSG.password : error.code === "same_password" ? "Choisissez un mot de passe différent de l'ancien." : MSG.generic);
      }
      await sb.auth.signOut({ scope: "others" });
      await audit(store, { orgId: null, actorId: data.user.id, action: "auth.password_reset", entityType: "profile", entityId: data.user.id });
      return { ok: true };
    }
    const t = verifyReset(token);
    const user = t ? await store.get("local_users", t.uid) : null;
    if (!t || !user || !samePassword(t.ph, user.password_hash)) throw new AppError(400, "reset_expired", MSG.expired);
    await store.update("local_users", user.id, { password_hash: await hashPassword(password) });
    await setLocalSession(user.id, user.email);
    await audit(store, { orgId: null, actorId: user.id, action: "auth.password_reset", entityType: "profile", entityId: user.id });
    return { ok: true };
  },
  { auth: false, rateLimit: 10 },
);
