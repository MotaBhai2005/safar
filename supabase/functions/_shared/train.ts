// Turns RailRadar's route into the halts the app shows.
export interface Halt {
  code: string; name: string; arrival: string | null; departure: string | null;
  day: number; halt_minutes: number | null; platform: string | null;
  lat: number | null; lng: number | null;
}

const minutes = (hhmm: unknown, day: number): number | null => {
  const m = typeof hhmm === "string" ? /^(\d{1,2}):(\d{2})/.exec(hhmm) : null;
  return m ? (day - 1) * 1440 + Number(m[1]) * 60 + Number(m[2]) : null;
};

export function toHalts(route: any[]): Halt[] {
  return (route ?? []).filter((s) => s?.isHalt !== false && s?.station).map((s) => {
    const a = minutes(s.arrival, s.arrivalDay ?? 1);
    const d = minutes(s.departure, s.departureDay ?? s.arrivalDay ?? 1);
    return {
      code: s.station.code,
      name: s.station.name,
      arrival: s.arrival || null,
      departure: s.departure || null,
      day: s.arrivalDay ?? s.departureDay ?? 1,
      halt_minutes: a !== null && d !== null && d >= a ? d - a : null,
      platform: s.platform || null,
      lat: s.station.lat ?? null,
      lng: s.station.lng ?? null,
    };
  });
}
