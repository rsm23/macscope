import type { HistoryPayload, HistoryRange, LiveDataDocument, MetricFrame, StoredEnvironment, UtilityAction } from "./types";

export const demoMac: StoredEnvironment = {
  environmentID: "demo", displayName: "Studio Mac · Demo", role: "operator",
  deviceID: "", memberID: "", relayURL: "", accessToken: "", accessExpiresAt: "",
  refreshToken: "", refreshExpiresAt: "",
};

const GiB = 1024 ** 3;
export function demoMetric(time: number): MetricFrame {
  const phase = time / 1000;
  return {
    schemaVersion: 1, timestamp: new Date(time).toISOString(),
    cpuPercent: 29 + 10 * Math.sin(phase / 3) + 7 * Math.cos(phase * 2),
    memoryPercent: 62.5, memoryUsedBytes: 20 * GiB, memoryTotalBytes: 32 * GiB,
    gpuPercent: 16 + 7 * Math.sin(phase / 5), anePercent: 3, thermalPressure: "Nominal",
    hottestSensorCelsius: 49, systemPowerWatts: 14.8, batteryPercent: 84, batteryCharging: false,
    networkDownloadBytesPerSecond: 3200000, networkUploadBytesPerSecond: 480000,
    storageUsedBytes: 320 * GiB, storageTotalBytes: 512 * GiB, alertState: "normal",
    activeAlertCount: 0, deepTelemetryAvailability: "Available", measuredMetricCount: 3, degradedMetricCount: 0,
    keepAwakeActive: true, keepAwakeEndsAt: new Date(time + 45 * 60_000).toISOString(),
    focusTimerActive: true, focusTimerLabel: "Focus 18:42",
  };
}

export function demoHistory(range: HistoryRange = "1h", now = Date.now()): HistoryPayload {
  const durationMs = range === "1h" ? 3600_000 : range === "6h" ? 6 * 3600_000 : range === "24h" ? 24 * 3600_000 : 7 * 86400_000;
  const count = 36;
  const step = durationMs / count;
  const make = (base: number, spread: number, wave: number) =>
    Array.from({ length: count }, (_, idx) => {
      const ts = new Date(now - (count - 1 - idx) * step).toISOString();
      const avg = Math.max(1, base + Math.sin(idx / wave) * spread + Math.cos(idx / 2) * (spread * 0.35));
      return { timestamp: ts, avg, min: Math.max(0, avg - spread * 0.25), max: avg + spread * 0.4 };
    });
  return {
    range,
    series: {
      "cpu.total": make(34, 16, 4.5),
      "memory.percent": make(63, 7, 7),
      "power.system": make(17, 8, 3.8),
      "thermal.hottest": make(54, 11, 5),
    },
  };
}

const apps = ["Safari", "Notes", "Finder", "Calendar", "Preview", "Mail"].map((name, i) => ({
  name, pid: 420 + i, bundle_identifier: "com.apple." + name.toLowerCase(), active: i === 0,
}));

export function demoStates(time: number) {
  const history = ["Review the launch checklist", "https://macscope.seifelmoulouk.com", "Design sync · Tuesday at 10 AM"]
    .map((text, i) => ({ id: String(i), text, kind: "Text", captured_at: new Date(time - 60000 * i).toISOString() }));
  return {
    windows: { applications: apps.slice(0, 3), installed_applications: apps },
    clipboard: { history, history_count: history.length, pinned_count: 0 },
  };
}

export function demoSnapshot(query = "", historyRange: HistoryRange = "1h"): LiveDataDocument {
  const sampledAt = new Date().toISOString();
  const processes = apps.slice(0, 3).map(({ name, pid }, i) => ({
    name, pid, cpuPercent: 14 - 5 * i, residentMemory: GiB / (i + 1), threads: 32 - 6 * i,
    bytesRead: 14500000, bytesWritten: 3250000, state: "Running", startedAt: sampledAt,
  })).filter(p => (p.name + " " + p.pid).toLowerCase().includes(query.trim().toLowerCase()));
  return { schemaVersion: 1, sampledAt, redacted: true, collectionCounts: { processes: processes.length }, data: {
    processes, summary: { model: "MacBook Pro", uptime: "3 days", system: "macOS" },
    cpu: { cpuUser: 19, cpuSystem: 10, cores: 12 }, memory: { pressure: "Normal", used: "20 GB", total: "32 GB" },
    battery: { charge: "84%", powerSource: "Battery" }, network: { activeInterface: "Wi-Fi" },
    storage: { free: "192 GB" }, thermals: { pressure: "Nominal" }, accelerators: { gpuCores: 18 },
    hardware: { chip: "Apple silicon" }, startup: { loginItems: 3 },
    history: demoHistory(historyRange),
    metrics: [{ name: "Temperature", value: 49, unit: "°C" }, { name: "System power", value: 14.8, unit: "W" }, { name: "Battery", value: 84, unit: "%" }],
  } };
}

function tool(id: string, title: string, summary: string, fields: Record<string, string> = {}): UtilityAction {
  return { id, title, summary, arguments: fields, module: id.split(".")[0]!, allowed: true,
    requiresDeviceAuthentication: false, risk: "mutation", producesArtifact: false, requiredPermissions: [] };
}

export const demoTools = [
  tool("power.keep-awake-start", "Start Keep Awake", "Keep your Mac awake during a download.", { duration_seconds: "Optional positive duration.", include_display: "Optional Boolean." }),
  tool("power.keep-awake-stop", "Stop Keep Awake", "Return to the normal sleep schedule."),
  tool("windows.arrange", "Arrange active window", "Choose where to place the front window.", { placement: "maximize, center, left_half or right_half." }),
  tool("windows.restore", "Restore previous layout", "Return the window to its last position."),
  tool("sound.set-system-volume", "Set system volume", "Adjust the current output level.", { value: "Number from 0 through 1." }),
  tool("sound.toggle-system-mute", "Toggle system mute", "Silence or restore the active output."),
];
