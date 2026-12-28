-- Rappels choisis pour UN événement (fiche événement > Rappels).
-- null : délais par défaut du profil ; '{}' : aucun rappel pour cet événement.
-- Écrit par le serveur (clé service_role) ; le déclencheur event_participants_guard
-- ne contrôle que l'événement, l'église, la personne et le rôle : cette colonne n'est pas bloquée.
alter table public.event_participants add column if not exists reminder_offsets integer[];
