import { useEffect, useRef, useState } from "react";
import { AppState, NativeModules, Platform } from "react-native";
import { sameReading, sessionReading, type SessionReading } from "./live-activity";
import { remoteStorage } from "./storage";
import type { MetricFrame } from "./types";

const bridge = Platform.OS === "ios" ? NativeModules.MacScopeActivity : undefined;
// Serialize updates across pairing switches, including async Activity.end calls.
let queue = Promise.resolve();

export function useLiveActivity(id: string | undefined, online: boolean, frame?: MetricFrame) {
  const [enabled, setEnabled] = useState<boolean | undefined>(id ? undefined : false);
  const [error, setError] = useState<string>();
  const [foreground, setForeground] = useState(AppState.currentState === "active");
  const last = useRef<{ reading?: SessionReading; waiting: boolean; sent: number } | undefined>(undefined);

  useEffect(() => {
    if (!bridge) return;
    if (id) void remoteStorage.liveActivity(id).then(setEnabled).catch(() => setEnabled(false));
    const sub = AppState.addEventListener("change", state => {
      if (state === "active") last.current = undefined;
      setForeground(state === "active");
    });
    return () => sub.remove();
  }, [id]);

  useEffect(() => {
    if (!bridge || enabled === undefined || !foreground) return;
    const now = Date.now();
    const waiting = !!(id && enabled && !frame && !online);
    const reading = id && enabled && online && frame ? sessionReading(frame, now) : undefined;
    if (last.current && last.current.waiting === waiting && sameReading(last.current.reading, reading) &&
        (!reading || now - last.current.sent < 300_000)) return;
    last.current = { reading, waiting, sent: now };
    const session = reading ? { pairing: id, ...reading } : waiting
      ? { pairing: id, waiting: true } : {};
    let current = true;
    queue = queue.then(() => bridge.sync(session)).then(() => {
      if (current) setError(undefined);
    }).catch(() => {
      if (current) setError("Check Live Activities in iOS Settings for MacScope Remote.");
    });
    return () => { current = false; };
  }, [enabled, foreground, frame, id, online]);

  async function toggle(value: boolean) {
    if (!id || !bridge) return;
    await remoteStorage.setLiveActivity(id, value);
    last.current = undefined;
    setEnabled(value);
  }
  return { available: !!bridge && !!id, enabled: !!enabled, error, toggle };
}
