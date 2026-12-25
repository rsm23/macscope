export const PROTOCOL_VERSION = 1;
export const MAX_MESSAGE_BYTES = 64 * 1024;

export type RemoteRole = "viewer" | "operator" | "owner";
export type ClientKind = "mac" | "mobile";
export type RemoteRisk = "read_only" | "mutation" | "sensitive" | "destructive";

export interface WireEnvelope {
  schemaVersion: number;
  id: string;
  kind: string;
  sentAt: string;
  environmentID?: string;
  payload: Record<string, unknown> | unknown[];
}

export interface SocketIdentity {
  environmentID: string;
  principalID: string;
  clientKind: ClientKind;
  role: RemoteRole;
  subscribedMetrics: boolean;
  windowStartedAt: number;
  messageCount: number;
}

export const canWrite = (role: RemoteRole): boolean => role === "operator" || role === "owner";
export const canManage = (role: RemoteRole): boolean => role === "owner";

export function parseEnvelope(input: string | ArrayBuffer): WireEnvelope {
  const text = typeof input === "string" ? input : new TextDecoder().decode(input);
  if (new TextEncoder().encode(text).byteLength > MAX_MESSAGE_BYTES) {
    throw new ProtocolError("payload_too_large", "Messages are limited to 64 KiB.");
  }
  const value: unknown = JSON.parse(text);
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new ProtocolError("invalid_envelope", "Expected a JSON object.");
  }
  const envelope = value as Partial<WireEnvelope>;
  if (envelope.schemaVersion !== PROTOCOL_VERSION || typeof envelope.kind !== "string" || typeof envelope.id !== "string") {
    throw new ProtocolError("unsupported_schema", "The remote protocol version is not supported.");
  }
  if (!envelope.payload || typeof envelope.payload !== "object") {
    throw new ProtocolError("invalid_payload", "The envelope payload is required.");
  }
  return envelope as WireEnvelope;
}

export function authorizeMobileEnvelope(envelope: WireEnvelope, identity: SocketIdentity): WireEnvelope {
  if (identity.clientKind !== "mobile") return envelope;
  const writeKinds = new Set(["command_prepare", "command_apply"]);
  if (writeKinds.has(envelope.kind) && !canWrite(identity.role)) {
    throw new ProtocolError("role_denied", "Viewer sessions cannot mutate a Mac.");
  }
  if (envelope.kind === "command_prepare") {
    const payload = envelope.payload as Record<string, unknown>;
    return {
      ...envelope,
      environmentID: identity.environmentID,
      payload: { ...payload, actorID: identity.principalID, role: identity.role },
    };
  }
  return { ...envelope, environmentID: identity.environmentID };
}

export function normalizeEnvelopeIdentifiers(envelope: WireEnvelope): WireEnvelope {
  const payload = Array.isArray(envelope.payload) ? envelope.payload : { ...envelope.payload };
  if (!Array.isArray(payload) && typeof payload.commandID === "string") {
    payload.commandID = payload.commandID.toLowerCase();
  }
  return { ...envelope, id: envelope.id.toLowerCase(), payload };
}

export class ProtocolError extends Error {
  constructor(
    readonly code: string,
    message: string,
  ) {
    super(message);
    this.name = "ProtocolError";
  }
}

export interface ExpoPushMessage {
  to: string;
  title: string;
  body: string;
  sound: "default";
  priority: "high";
  channelId?: string;
  ttl: number;
  data: Record<string, string | undefined>;
}

export function buildExpoPushMessages(
  targets: Array<{ device_id: string; push_token: string; platform?: string }>,
  envelope: WireEnvelope,
  category: "alerts" | "presence" | "commands",
): ExpoPushMessage[] {
  const payload = envelope.payload as Record<string, unknown>;
  const title = category === "alerts"
    ? String(payload.title ?? "MacScope alert")
    : category === "presence"
      ? "MacScope connection"
      : "Remote command";
  const message = category === "alerts"
    ? String(payload.message ?? "A configured MacScope threshold was reached.")
    : category === "presence"
      ? payload.online === true ? "The Mac came online." : "The Mac went offline."
      : payload.accepted === true ? "The remote command completed." : "The remote command failed.";
  const data: Record<string, string | undefined> = {
    environmentID: envelope.environmentID,
    kind: envelope.kind,
    envelopeID: envelope.id,
    commandID: typeof payload.commandID === "string" ? payload.commandID : undefined,
    actionID: typeof payload.actionID === "string" ? payload.actionID : undefined,
    accepted: typeof payload.accepted === "boolean" ? String(payload.accepted) : undefined,
    errorCode: typeof payload.errorCode === "string" ? payload.errorCode.slice(0, 120) : undefined,
  };
  return targets.map(({ push_token, platform }) => ({
    to: push_token,
    title: title.slice(0, 100),
    body: message.slice(0, 300),
    sound: "default",
    priority: "high",
    ...(platform === "android" ? { channelId: "macscope-alerts" } : {}),
    ttl: 300,
    data,
  }));
}
