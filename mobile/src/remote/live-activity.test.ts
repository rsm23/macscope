import { describe, expect, it } from "vitest";
import { demoMetric } from "./demo";
import { sameReading, sessionReading } from "./live-activity";

describe("Live Activity session clocks", () => {
  const now = Date.parse("2026-12-26T01:00:00Z");
  const frame = demoMetric(now);

  it("uses the sample time and keeps both sessions without exposing device metrics", () => {
    expect(sessionReading(frame, now + 2000)).toEqual({
      mode: "Focus", timerAnchor: now + 1122000, awake: true, awakeUntil: now + 2700000,
    });
  });
  it("handles breaks, long countdowns and stopwatches", () => {
    for (const [label, offset] of [["Break 04:32", 272], ["Timer 125:00", 7500], ["Stopwatch 03:15", -195]] as const) {
      expect(sessionReading({ ...frame, focusTimerLabel: label }, now)?.timerAnchor).toBe(now + offset * 1000);
    }
  });
  it("drops stale, stopped, expired and untrusted readings", () => {
    expect(sessionReading(frame, now + 61_000)).toBeUndefined();
    for (const label of ["Focus 00:01", "Unknown 03:00", "Break 00:88", "Focus 01:00\nsecret"]) {
      expect(sessionReading({ ...frame, focusTimerLabel: label, keepAwakeActive: false }, now + 2000)).toBeUndefined();
    }
    expect(sessionReading({ ...frame, focusTimerActive: false, keepAwakeEndsAt: frame.timestamp }, now)).toBeUndefined();
    expect(sessionReading({ ...frame, focusTimerActive: false, keepAwakeEndsAt: undefined }, now)).toEqual({ awake: true });
  });
  it("ignores subsecond sample drift but detects session changes", () => {
    const first = sessionReading(frame, now);
    const next = sessionReading({ ...frame, timestamp: new Date(now + 1230).toISOString(), focusTimerLabel: "Focus 18:41" }, now + 1500);
    expect(sameReading(first, next)).toBe(true);
    expect(sameReading(first, { ...next!, awake: false })).toBe(false);
    expect(sameReading(first, { ...next!, timerAnchor: now + 30000 })).toBe(false);
    expect(sameReading(first, undefined)).toBe(false);
  });
});
