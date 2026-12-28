import { z } from "zod";
import { after } from "next/server";
import { api, body, sharedRateLimit } from "@/lib/http/api";
import { env } from "@/lib/env";
import { getStore } from "@/lib/db";
import { AppError, errMsg } from "@/lib/errors";
import { log } from "@/lib/audit";
import { smtpSender } from "@/lib/channels/email";
import { newResetToken, supabaseServer } from "@/lib/auth/session";

const schema = z.object({
  email: z.string().trim().toLowerCase().email("Cette adresse e-mail semble incomplète (exemple : prenom@exemple.ch)."),
});

/**
 * Mot de passe oublié. Réponse toujours identique ({ ok: true }), que le compte
 * existe ou non : la page ne permet pas de savoir qui est inscrit.
 * Seule exception : la démo locale sans SMTP renvoie le lien (demoLink).
 */
export const POST = api(
  async ({ req }) => {
    const { email } = await body(req, schema);
    if (!(await sharedRateLimit(`forgot:${email}`, 3, 3600))) {
      throw new AppError(429, "rate_limited", "Plusieurs demandes ont déjà été faites pour cette adresse. Regardez vos e-mails (et les indésirables), ou réessayez dans une heure.");
    }
    if (env.dataBackend === "supabase") {
      const { error } = await (await supabaseServer()).auth.resetPasswordForEmail(email, { redirectTo: `${env.appUrl}/nouveau-mot-de-passe` });
      if (error) log("warn", "password_reset_request_failed", { error: error.message });
      return { ok: true };
    }
    const [user] = await getStore().select("local_users", { where: [["email", "eq", email]] });
    if (!user) return { ok: true };
    // Le jeton est dans le fragment (#) : jamais envoyé au serveur ni dans l'en-tête Referer.
    const link = `${env.appUrl}/nouveau-mot-de-passe#jeton=${encodeURIComponent(newResetToken(user))}`;
    if (smtpSender.available) {
      after(() =>
        smtpSender
          .send({
            to: user.email,
            subject: "CellConnect : choisir un nouveau mot de passe",
            text: `Bonjour,\n\nVous avez demandé à changer votre mot de passe CellConnect. Ouvrez ce lien (valable 30 minutes, une seule fois) :\n\n${link}\n\nSi vous n'avez rien demandé, ignorez simplement cet e-mail : votre mot de passe reste le même.`,
          })
          .catch((e) => log("warn", "password_reset_email_failed", { error: errMsg(e) })),
      );
      return { ok: true };
    }
    if (env.localDemo) return { ok: true, demoLink: link };
    log("warn", "password_reset_no_smtp", {});
    return { ok: true };
  },
  { auth: false, rateLimit: 5 },
);
