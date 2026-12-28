import { NextResponse } from "next/server";
import { api } from "@/lib/http/api";
import { env } from "@/lib/env";
import { log } from "@/lib/audit";
import { supabaseServer } from "@/lib/auth/session";

/**
 * Lien de l'e-mail « mot de passe oublié » de Supabase
 * (modèle : {{ .SiteURL }}/api/auth/confirm?token_hash={{ .TokenHash }}&type=recovery).
 * Ouvre une session de récupération, puis renvoie vers le choix du nouveau mot de passe.
 */
export const GET = api(
  async ({ req }) => {
    const tokenHash = req.nextUrl.searchParams.get("token_hash");
    const type = req.nextUrl.searchParams.get("type");
    let ok = false;
    if (tokenHash && type === "recovery") {
      const { error } = await (await supabaseServer()).auth.verifyOtp({ type: "recovery", token_hash: tokenHash });
      if (error) log("warn", "password_reset_confirm_failed", { error: error.message });
      ok = !error;
    }
    return NextResponse.redirect(new URL(ok ? "/nouveau-mot-de-passe" : "/mot-de-passe-oublie?expire=1", env.appUrl));
  },
  { auth: false, rateLimit: 10 },
);
