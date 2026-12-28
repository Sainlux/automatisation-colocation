/** Adresse interne d'une notification (fonctions pures, partagées par l'interface et le serveur). */

export interface NotificationData {
  url?: string;
  eventId?: string;
  conflictId?: string;
  invitationId?: string;
  occurrenceStart?: string;
}

/** Chemin interne sûr : commence par « / », mais ni « // » ni « /\ » (adresses externes déguisées). */
export const isInternalPath = (v: unknown): v is string => typeof v === "string" && /^\/(?![/\\])/.test(v);

/** Lien d'une notification : data.url interne, sinon le conflit, sinon l'événement (à la bonne date). */
export function notificationHref(data: NotificationData | null | undefined): string | null {
  if (!data) return null;
  if (isInternalPath(data.url)) return data.url;
  if (data.conflictId) return `/conflits#conflit-${encodeURIComponent(data.conflictId)}`;
  if (data.eventId) {
    const q = data.occurrenceStart ? `?occurrence=${encodeURIComponent(data.occurrenceStart)}` : "";
    return `/evenements/${encodeURIComponent(data.eventId)}${q}`;
  }
  return null;
}
