"use client";

import FullCalendar from "@fullcalendar/react";
import dayGridPlugin from "@fullcalendar/daygrid";
import timeGridPlugin from "@fullcalendar/timegrid";
import listPlugin from "@fullcalendar/list";
import interactionPlugin, { type DateClickArg } from "@fullcalendar/interaction";
import luxonPlugin from "@fullcalendar/luxon3";
import frLocale from "@fullcalendar/core/locales/fr";
import type { DatesSetArg, EventContentArg, EventSourceFuncArg } from "@fullcalendar/core";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from "react";
import { apiFetch, errorText } from "@/lib/client/api";
import { cn } from "@/lib/utils";
import { EventBadges, eventHref, type CalItem } from "./event-list";
import { frTypo } from "./text";

const MOBILE_QUERY = "(max-width: 640px)";
const MOBILE_VIEWS = ["listMonth", "listDay", "timeGridDay", "dayGridMonth"];
const DESKTOP_VIEWS = ["dayGridMonth", "timeGridWeek", "timeGridDay", "listMonth", "listDay"];
const STORAGE_KEY = "cc:agenda";

type Saved = { view?: string; date?: string };
type Ext = Pick<CalItem, "eventId" | "location" | "meetingUrl" | "hasConflict" | "myStatus" | "status" | "groupName" | "recurring" | "moved" | "occurrenceStart">;

/** Vue et date affichées, mémorisées pour l'onglet (stockage indisponible : on repart de zéro). */
function readSaved(): Saved {
  try {
    const raw = sessionStorage.getItem(STORAGE_KEY);
    return raw ? (JSON.parse(raw) as Saved) : {};
  } catch {
    return {};
  }
}
function writeSaved(s: Saved) {
  try {
    sessionStorage.setItem(STORAGE_KEY, JSON.stringify(s));
  } catch {
    /* navigation privée ou stockage bloqué : sans conséquence */
  }
}

const DARK_TEXT = "#12110f";
const LIGHT_TEXT = "#ffffff";

/** Luminance relative (WCAG) d'une couleur #rrggbb. */
function luminance(hex: string): number {
  const n = parseInt(hex.slice(1), 16);
  const lin = (c: number) => {
    const v = c / 255;
    return v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * lin((n >> 16) & 255) + 0.7152 * lin((n >> 8) & 255) + 0.0722 * lin(n & 255);
}

const contrast = (a: number, b: number) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);

/** Texte lisible sur la couleur d'un groupe (choisie librement) : celle des deux encres qui contraste le plus. */
export function readableOn(hex: string | null): string | undefined {
  if (!hex || !/^#[0-9a-f]{6}$/i.test(hex)) return undefined;
  const bg = luminance(hex);
  return contrast(bg, luminance(DARK_TEXT)) >= contrast(bg, luminance(LIGHT_TEXT)) ? DARK_TEXT : LIGHT_TEXT;
}

/**
 * Mention écrite en tête du titre : l'état ne repose jamais sur la seule couleur
 * (bordure orange, hachures), il est aussi lu par les lecteurs d'écran.
 */
function eventPrefix(x: Ext): string {
  if (x.status === "cancelled") return "";
  if (x.hasConflict) return "Conflit · ";
  if (x.myStatus === "invited") return "Invitation · ";
  return "";
}

/**
 * Vue liste : chaque événement est un vrai lien (atteint avec Tab), avec un titre lisible
 * et des pastilles (conflit, visio, lieu…) qui passent à la ligne à 320 px.
 */
function ListEventContent({ event }: EventContentArg) {
  const x = event.extendedProps as Ext;
  const prefix = eventPrefix(x);
  return (
    <Link href={eventHref(x, "agenda")} className="block min-w-0 rounded-md text-fg no-underline">
      <span className={cn("block font-medium wrap-anywhere", x.status === "cancelled" && "text-muted line-through")}>
        {prefix && <span className="sr-only">{prefix}</span>}
        {frTypo(event.title)}
      </span>
      {x.groupName && <span className="block text-xs text-muted wrap-anywhere">{x.groupName}</span>}
      <EventBadges item={x} className="mt-1" />
    </Link>
  );
}

/** Vues Semaine et Jour : heure puis titre, précédé de la mention « Conflit · » ou « Invitation · ». */
function TimeGridEventContent({ event, timeText }: EventContentArg) {
  const prefix = eventPrefix(event.extendedProps as Ext);
  return (
    <div className="fc-event-main-frame" title={event.title}>
      {timeText && <div className="fc-event-time">{timeText}</div>}
      <div className="fc-event-title-container">
        <div className="fc-event-title fc-sticky">
          {prefix && <span className="font-semibold">{prefix}</span>}
          {frTypo(event.title)}
        </div>
      </div>
    </div>
  );
}

/**
 * Vue Mois : pastille (masquée par CSS quand FullCalendar affiche un bloc), heure, titre et mention.
 * La pastille reprend la couleur de l'événement, comme le rendu par défaut.
 */
function DayGridEventContent({ event, timeText, borderColor, backgroundColor }: EventContentArg) {
  const prefix = eventPrefix(event.extendedProps as Ext);
  return (
    <span className="ev-frame">
      <span aria-hidden className="fc-daygrid-event-dot" style={{ borderColor: borderColor || backgroundColor || undefined }} />
      {timeText && <span className="fc-event-time">{timeText}</span>}
      <span className="fc-event-title">
        {prefix && <span className="font-semibold">{prefix}</span>}
        {frTypo(event.title)}
      </span>
    </span>
  );
}

const FEMININE = /semaine|année/i;
/** Libellés d'accessibilité de FullCalendar (la locale « fr » ne les fournit pas). */
const A11Y_HINTS = {
  buttonHints: {
    prev: (unit: string) => `${unit} ${FEMININE.test(unit) ? "précédente" : "précédent"}`,
    next: (unit: string) => `${unit} ${FEMININE.test(unit) ? "suivante" : "suivant"}`,
    today: (unit: string) => (/jour/i.test(unit) ? "Aujourd'hui" : FEMININE.test(unit) ? `Cette ${unit.toLowerCase()}` : `Ce ${unit.toLowerCase()}`),
  },
  viewHint: (buttonText: string) => `Vue ${buttonText.toLowerCase()}`,
  navLinkHint: "Voir le $0",
  moreLinkHint: (n: number) => (n === 1 ? "Voir un autre événement" : `Voir ${n} autres événements`),
  moreLinkText: (n: number) => (n === 1 ? "+1 autre" : `+${n} autres`),
  closeHint: "Fermer",
  timeHint: "Heure",
  eventHint: "Événement",
};

/**
 * Agenda (FullCalendar). La source d'événements est stable : changer de calendrier affiché
 * (scope) ou demander une nouvelle tentative (refreshKey) relance le chargement sans remonter le composant.
 */
export function CalendarView({ scope, timezone, onError, refreshKey = 0 }: { scope: string; timezone: string; onError: (m: string | null) => void; refreshKey?: number }) {
  const router = useRouter();
  const calendar = useRef<FullCalendar>(null);
  const [loading, setLoading] = useState(true);
  const mobile = useSyncExternalStore(
    (cb) => {
      const mq = matchMedia(MOBILE_QUERY);
      mq.addEventListener("change", cb);
      return () => mq.removeEventListener("change", cb);
    },
    () => matchMedia(MOBILE_QUERY).matches,
    () => false,
  );

  // Valeurs lues par la source d'événements sans la recréer.
  const onErrorRef = useRef(onError);
  useEffect(() => {
    onErrorRef.current = onError;
  }, [onError]);
  const fetched = useRef({ scope, refreshKey });
  useEffect(() => {
    const prev = fetched.current;
    if (prev.scope === scope && prev.refreshKey === refreshKey) return;
    fetched.current = { scope, refreshKey };
    calendar.current?.getApi().refetchEvents();
  }, [scope, refreshKey]);

  const load = useCallback(async (info: EventSourceFuncArg) => {
    try {
      const q = new URLSearchParams({ from: info.start.toISOString(), to: info.end.toISOString(), scope: fetched.current.scope, includeCancelled: "1" });
      const { items } = await apiFetch<{ items: CalItem[] }>(`/api/events?${q}`);
      onErrorRef.current(null);
      return items.map((e) => {
        const cancelled = e.status === "cancelled";
        const ext: Ext = {
          eventId: e.eventId,
          location: e.location,
          meetingUrl: e.meetingUrl,
          hasConflict: e.hasConflict,
          myStatus: e.myStatus,
          status: e.status,
          groupName: e.groupName,
          recurring: e.recurring,
          moved: e.moved,
          occurrenceStart: e.occurrenceStart,
        };
        return {
          id: e.id,
          title: e.title,
          start: e.start,
          end: e.end,
          backgroundColor: cancelled ? "transparent" : (e.color ?? undefined),
          borderColor: e.hasConflict && !cancelled ? "var(--warning)" : (e.color ?? undefined),
          // Sans cela, le texte suit --primary-fg (presque noir en mode sombre), illisible sur une couleur de groupe foncée.
          textColor: cancelled ? "var(--muted)" : readableOn(e.color),
          classNames: [e.hasConflict && !cancelled ? "ev-conflict" : "", cancelled ? "line-through" : "", e.myStatus === "invited" && !cancelled ? "ev-invited" : ""].filter(Boolean),
          extendedProps: ext,
        };
      });
    } catch (err) {
      onErrorRef.current(errorText(err, "Les événements n'ont pas pu être lus. Réessayez."));
      return [];
    }
  }, []);

  // Relu à chaque bascule mobile / bureau (le calendrier est alors remonté).
  const initial = useMemo(() => {
    const saved = readSaved();
    const allowed = mobile ? MOBILE_VIEWS : DESKTOP_VIEWS;
    return {
      view: saved.view && allowed.includes(saved.view) ? saved.view : mobile ? "listMonth" : "timeGridWeek",
      date: saved.date && /^\d{4}-\d{2}-\d{2}$/.test(saved.date) ? saved.date : undefined,
    };
  }, [mobile]);

  const views = useMemo(
    () => ({
      // Téléphone : l'heure de début seule tient sur une ligne.
      listMonth: { eventContent: ListEventContent, displayEventEnd: !mobile },
      listDay: { eventContent: ListEventContent },
      timeGridWeek: { eventContent: TimeGridEventContent },
      timeGridDay: { eventContent: TimeGridEventContent },
      // Mois sur mobile : deux pastilles par jour au plus, « +n » ouvre la liste du jour.
      dayGridMonth: { eventContent: DayGridEventContent, ...(mobile ? { dayMaxEvents: 2, eventDisplay: "list-item", moreLinkClick: "listDay", moreLinkContent: (a: { num: number }) => `+${a.num}` } : { dayMaxEvents: 3 }) },
    }),
    [mobile],
  );

  function onDatesSet(info: DatesSetArg) {
    const api = info.view.calendar;
    writeSaved({ view: info.view.type, date: api.formatIso(api.getDate(), true) });
  }

  function onDateClick(info: DateClickArg) {
    // Vue Mois : toucher un jour montre ce jour ; dans les vues horaires, on crée un événement à l'heure touchée.
    if (info.view.type === "dayGridMonth") {
      info.view.calendar.changeView(mobile ? "listDay" : "timeGridDay", info.dateStr.slice(0, 10));
      return;
    }
    router.push(`/evenements/nouveau?date=${info.dateStr.slice(0, 10)}${info.dateStr.length > 10 ? `&heure=${info.dateStr.slice(11, 16)}` : ""}`);
  }

  return (
    <div className="relative" aria-busy={loading}>
      <div aria-hidden className={cn("absolute inset-x-0 -top-2 h-1 rounded-full bg-primary/50", loading ? "animate-pulse" : "invisible")} />
      <FullCalendar
        key={mobile ? "mobile" : "desktop"}
        ref={calendar}
        plugins={[dayGridPlugin, timeGridPlugin, listPlugin, interactionPlugin, luxonPlugin]}
        locale={frLocale}
        timeZone={timezone}
        initialView={initial.view}
        initialDate={initial.date}
        headerToolbar={mobile ? { left: "", center: "title", right: "prev,today,next" } : { left: "prev,next today", center: "title", right: "dayGridMonth,timeGridWeek,timeGridDay,listMonth" }}
        footerToolbar={mobile ? { center: "listMonth,timeGridDay,dayGridMonth" } : false}
        buttonText={{ today: "Aujourd'hui", month: "Mois", week: "Semaine", day: "Jour", list: "Liste" }}
        {...A11Y_HINTS}
        views={views}
        eventTimeFormat={{ hour: "2-digit", minute: "2-digit", hour12: false }}
        slotLabelFormat={{ hour: "2-digit", minute: "2-digit", hour12: false }}
        defaultRangeSeparator=" – "
        height="auto"
        // Aucun événement « toute la journée » dans CellConnect : la rangée vide ne ferait que prendre de la place.
        allDaySlot={false}
        nowIndicator
        slotMinTime="06:00:00"
        slotMaxTime="24:00:00"
        firstDay={1}
        events={load}
        loading={setLoading}
        datesSet={onDatesSet}
        eventClick={(info) => {
          // Vue liste : le lien de l'événement fait déjà la navigation.
          if ((info.jsEvent.target as Element | null)?.closest?.("a[href]")) return;
          info.jsEvent.preventDefault();
          const x = info.event.extendedProps as Ext;
          router.push(eventHref(x, "agenda"));
        }}
        dateClick={onDateClick}
        noEventsText={loading ? "" : "Aucun événement sur cette période"}
      />
    </div>
  );
}
