export type RemoteRole = "viewer" | "operator" | "owner";
export type RemoteRisk = "read_only" | "mutation" | "sensitive" | "destructive";
export type ConnectionState = "offline" | "connecting" | "online" | "reconnecting" | "error";

export interface StoredEnvironment {
  environmentID: string;
  relayURL: string;
  displayName: string;
  memberID: string;
  deviceID: string;
  role: RemoteRole;
  accessToken: string;
  accessExpiresAt: string;
  refreshToken: string;
  refreshExpiresAt: string;
}

export interface PairingRedemption {
  environmentID: string;
  memberID: string;
  deviceID: string;
  role: RemoteRole;
  accessToken: string;
  accessExpiresAt: string;
  refreshToken: string;
  refreshExpiresAt: string;
}

export interface MetricFrame {
  schemaVersion: 1;
  timestamp: string;
  cpuPercent: number;
  memoryPercent: number;
  memoryUsedBytes: number;
  memoryTotalBytes: number;
  gpuPercent?: number;
  anePercent?: number;
  thermalPressure?: string;
  hottestSensorCelsius?: number;
  systemPowerWatts?: number;
  batteryPercent?: number;
  batteryCharging: boolean;
  networkDownloadBytesPerSecond: number;
  networkUploadBytesPerSecond: number;
  storageUsedBytes: number;
  storageTotalBytes: number;
  alertState: "normal" | "alert";
  activeAlertCount: number;
  deepTelemetryAvailability: string;
  measuredMetricCount: number;
  degradedMetricCount: number;
  keepAwakeActive?: boolean;
  keepAwakeEndsAt?: string;
  focusTimerActive?: boolean;
  focusTimerLabel?: string;
}

export interface Presence {
  schemaVersion: 1;
  environmentID: string;
  macName: string;
  online: boolean;
  appVersion: string;
  protocolVersion: number;
  lastHeartbeatAt: string;
  capabilities: string[];
}

export interface RemoteFeature {
  schemaVersion: 1;
  id: string;
  kind: "feature_hub" | "macos";
  title: string;
  summary: string;
  enabled: boolean | null;
  writable: boolean;
  experimental: boolean;
  availability: string;
}

export interface UtilityAction {
  id: string;
  module: string;
  title: string;
  summary: string;
  arguments: Record<string, string>;
  risk: RemoteRisk;
  allowed: boolean;
  requiresDeviceAuthentication: boolean;
  producesArtifact: boolean;
  requiredPermissions: string[];
}

export interface RemoteArtifact {
  id: string;
  kind: "screenshot" | "recording" | "clipboard_image";
  name: string;
  mimeType: string;
  byteCount: number;
  modifiedAt: string;
}

export interface ArtifactChunk {
  artifact: RemoteArtifact;
  offset: number;
  byteCount: number;
  endOfFile: boolean;
  base64: string;
}

export interface ArtifactDownload {
  uri?: string;
  progress: number;
  downloading: boolean;
  error?: string;
}

export type HistoryRange = "1h" | "6h" | "24h" | "7d";

export interface HistoryPoint {
  timestamp: string;
  avg: number;
  min: number;
  max: number;
}

export interface HistoryPayload {
  range: HistoryRange;
  series: Record<string, HistoryPoint[]>;
}

export type SnapshotSection = "summary" | "cpu" | "memory" | "battery" | "network" | "storage" | "processes" | "startup" | "hardware" | "thermals" | "accelerators" | "metrics" | "history";

export interface ProcessSnapshot {
  pid: number;
  parentPID: number;
  name: string;
  state: string;
  cpuPercent: number;
  residentMemory: number;
  virtualMemory: number;
  threads: number;
  bytesRead: number;
  bytesWritten: number;
  startedAt?: string;
  availability: string;
}

export interface LiveDataDocument {
  schemaVersion: number;
  sampledAt: string;
  redacted: boolean;
  collectionCounts: Record<string, number>;
  data: Partial<Record<SnapshotSection, unknown>>;
}

export interface PreparedCommand {
  schemaVersion: 1;
  commandID: string;
  approvalToken: string;
  actionID: string;
  title?: string;
  summary?: string;
  risk: RemoteRisk;
  confirmation: string;
  expiresAt: string;
  requiresDeviceAuthentication: boolean;
  warning?: string;
  restartEffect?: string;
}

export interface CommandResult {
  schemaVersion: 1;
  commandID: string;
  actionID: string;
  accepted: boolean;
  completedAt: string;
  result?: unknown;
  errorCode?: string;
  errorMessage?: string;
}

export interface RemoteMember {
  id: string;
  displayName: string;
  role: RemoteRole;
  deviceCount: number;
  lastSeenAt?: string;
}

export interface AuditEvent {
  id: string;
  actorName: string;
  actionID: string;
  risk: RemoteRisk;
  outcome: string;
  createdAt: string;
}

export interface WireEnvelope<T = Record<string, unknown> | unknown[]> {
  schemaVersion: 1;
  id: string;
  kind: string;
  sentAt: string;
  environmentID?: string;
  payload: T;
}

export interface EnvironmentSummary {
  members: RemoteMember[];
  audit: AuditEvent[];
}

export interface NotificationPreferences {
  alerts: boolean;
  presence: boolean;
  commands: boolean;
}
