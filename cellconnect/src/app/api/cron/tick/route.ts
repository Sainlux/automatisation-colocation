import { NextResponse, type NextRequest } from "next/server";
import { env } from "@/lib/env";
import { getStore } from "@/lib/db";
import { smtpSender } from "@/lib/channels/email";
import { safeEqual } from "@/lib/auth/crypto";
import { log } from "@/lib/audit";
import { errMsg } from "@/lib/errors";
import { jsonError } from "@/lib/http/api";
import { pullAllConnections, tick } from "@/lib/worker";

export const maxDuration = 60;

/** Tâches planifiées (Vercel Cron) — protégé par CRON_SECRET (Authorization: Bearer). */
export async function GET(req: NextRequest) {
  const secret = env.cronSecret;
  const auth = req.headers.get("authorization") ?? "";
  if (!secret || !safeEqual(auth, `Bearer ${secret}`)) return jsonError(401, "unauthorized", "Accès refusé.");
  try {
    const store = getStore();
    const report = await tick(store, smtpSender);
    const pull = req.nextUrl.searchParams.get("pull") === "1" ? await pullAllConnections(store, smtpSender) : null;
    // 500 si une étape a échoué : le planificateur externe (cron-job.org) peut alerter.
    return NextResponse.json({ ...report, pulled: pull?.pulled ?? 0 }, { status: report.failedSteps > 0 ? 500 : 200 });
  } catch (e) {
    log("error", "cron_tick_failed", { error: errMsg(e) });
    return jsonError(500, "internal", "Le passage planifié a échoué. Il sera retenté au prochain déclenchement.");
  }
}
