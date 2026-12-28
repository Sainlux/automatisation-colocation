import { NextResponse, type NextRequest } from "next/server";
import { env, integrationStatus } from "@/lib/env";
import { getStore, supabaseAdmin } from "@/lib/db";
import { serverNow } from "@/lib/clock";
import { safeEqual } from "@/lib/auth/crypto";
import { log } from "@/lib/audit";

/**
 * Sonde de disponibilité. Réponse publique minimale { ok } ; le détail des
 * intégrations n'est donné qu'avec Authorization: Bearer <CRON_SECRET>.
 * En mode Supabase, la base est réellement interrogée (503 si elle ne répond pas).
 * 503 aussi si un rappel programmé a plus de 30 min de retard (worker / cron arrêté).
 */
const LATE_MS = 30 * 60000;

export async function GET(req: NextRequest) {
  let backend;
  let late;
  try {
    backend = env.dataBackend;
    if (backend === "supabase") {
      const { error } = await supabaseAdmin().from("profiles").select("id").limit(1);
      if (error) throw new Error(error.message);
    }
    late = await getStore().select("reminders", {
      where: [["status", "eq", "scheduled"], ["remind_at", "lt", new Date(serverNow().getTime() - LATE_MS).toISOString()]],
      limit: 1,
    });
  } catch (e) {
    log("error", "health_check_failed", { error: (e as Error).message });
    return NextResponse.json({ ok: false }, { status: 503, headers: { "cache-control": "no-store" } });
  }
  if (late.length > 0) {
    // Aucune donnée personnelle dans le journal : seulement le constat.
    log("error", "health_reminders_late", {});
    return NextResponse.json({ ok: false }, { status: 503, headers: { "cache-control": "no-store" } });
  }
  const secret = env.cronSecret;
  const auth = req.headers.get("authorization") ?? "";
  if (secret && safeEqual(auth, `Bearer ${secret}`)) {
    const s = integrationStatus();
    return NextResponse.json({ ok: true, backend, ai: s.ai.available, email: s.email.available, google: s.google.available }, { headers: { "cache-control": "no-store" } });
  }
  return NextResponse.json({ ok: true }, { headers: { "cache-control": "no-store" } });
}
