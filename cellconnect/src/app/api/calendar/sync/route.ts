import { api } from "@/lib/http/api";
import { processSyncTasks, pullAllConnections } from "@/lib/worker";

/** Synchronisation manuelle : envoie MES modifications en attente puis importe MES événements externes. */
export const POST = api(
  async ({ ctx }) => {
    const push = await processSyncTasks(ctx.store, ctx.now(), ctx.userId);
    const pull = await pullAllConnections(ctx.store, ctx.mailer, ctx.userId, ctx.now());
    return { pushed: push.syncs, pushErrors: push.errors, imported: pull.pulled };
  },
  { rateLimit: 6 },
);
