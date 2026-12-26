import type { MetricFrame } from "./types";

export interface SessionReading {
  mode?: string;
  timerAnchor?: number;
  awake: boolean;
  awakeUntil?: number;
}

// The Mac reports whole minutes and seconds, including durations over an hour.
// Only send known timer names and absolute dates across the native bridge.
export function sessionReading(frame: MetricFrame, now: number): SessionReading | undefined {
  const sampled = Date.parse(frame.timestamp);
  if (!Number.isFinite(sampled) || Math.abs(sampled - now) > 60_000) return;
  const until = frame.keepAwakeEndsAt ? Date.parse(frame.keepAwakeEndsAt) : undefined;
  const awake = frame.keepAwakeActive === true && (until === undefined || until > now);
  const reading: SessionReading = { awake, awakeUntil: awake ? until : undefined };
  const timer = frame.focusTimerActive === true && /^(Focus|Break|Timer|Stopwatch) (\d{2,6}):([0-5]\d)$/.exec(frame.focusTimerLabel ?? "");
  if (timer) {
    const duration = (Number(timer[2]) * 60 + Number(timer[3])) * 1000;
    const up = timer[1] === "Stopwatch";
    const anchor = sampled + (up ? -duration : duration);
    if (up || anchor > now) {
      reading.mode = timer[1];
      reading.timerAnchor = anchor;
    }
  }
  return reading.mode || awake ? reading : undefined;
}

export function sameReading(a?: SessionReading, b?: SessionReading) {
  return a?.mode === b?.mode && a?.awake === b?.awake && a?.awakeUntil === b?.awakeUntil &&
    Math.abs((a?.timerAnchor ?? 0) - (b?.timerAnchor ?? 0)) < 2000;
}
