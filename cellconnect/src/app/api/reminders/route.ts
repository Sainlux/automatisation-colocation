import { z } from "zod";
import { api, body } from "@/lib/http/api";
import { loadViewableEvent } from "@/lib/auth/permissions";
import { badRequest } from "@/lib/errors";
import { cancelReminders, scheduleForParticipant } from "@/lib/agents/reminder-agent";
import { reminderOffsetsSchema } from "@/lib/schemas/reminder";

/** Définit les rappels personnels d'un événement (remplace les rappels programmés). */
const schema = z.object({ eventId: z.string().uuid(), offsets: reminderOffsetsSchema });
export const POST = api(async ({ req, ctx }) => {
  const { eventId, offsets } = await body(req, schema);
  const event = await loadViewableEvent(ctx, eventId);
  const [me] = await ctx.store.select("event_participants", { where: [["event_id", "eq", event.id], ["user_id", "eq", ctx.userId]] });
  if (!me || !["accepted", "tentative", "invited"].includes(me.status)) throw badRequest("Vous ne participez pas à cet événement.");
  // Choix propre à cet événement : la prolongation des séries et les délais du profil le respectent.
  await ctx.store.update("event_participants", me.id, { reminder_offsets: offsets });
  await cancelReminders(ctx.store, event.id, ctx.userId);
  const created = await scheduleForParticipant(ctx.store, event, ctx.userId, offsets, ctx.now());
  return { reminders: created };
});
