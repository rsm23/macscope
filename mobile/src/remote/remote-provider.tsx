import NetInfo from "@react-native-community/netinfo";
import Constants from "expo-constants";
import * as Device from "expo-device";
import * as Haptics from "expo-haptics";
import { Directory, EncodingType, File, Paths } from "expo-file-system";
import * as Notifications from "expo-notifications";
import { router } from "expo-router";
import React, { createContext, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { AppState, Text } from "react-native";
import { demoMac, demoMetric, demoSnapshot, demoStates, demoTools } from "./demo";
import { RemoteApi, RemoteApiError } from "./api";
import { DEFAULT_PINNED_ACTIONS, remoteStorage } from "./storage";
import { reconnectDelay } from "./security";
import { useLiveActivity } from "./use-live-activity";
import { notificationTarget } from "./notification-routing";
import { newUUID } from "./ids";
import { webSocketURL } from "./urls";
import type {
  AuditEvent,
  ArtifactChunk,
  ArtifactDownload,
  CommandResult,
  ConnectionState,
  EnvironmentSummary,
  HistoryRange,
  MetricFrame,
  LiveDataDocument,
  NotificationPreferences,
  PreparedCommand,
  Presence,
  RemoteFeature,
  RemoteArtifact,
  RemoteMember,
  RemoteRole,
  StoredEnvironment,
  SnapshotSection,
  UtilityAction,
  WireEnvelope,
} from "./types";

Notifications.setNotificationHandler({
  handleNotification: async () => ({
    shouldPlaySound: false,
    shouldSetBadge: false,
    shouldShowBanner: true,
    shouldShowList: true,
  }),
});

interface RemoteContextValue {
  demo: boolean;
  setDemo(value: boolean): void;
  approval(id?: string): PreparedCommand | undefined;
  environments: StoredEnvironment[];
  activeEnvironment?: StoredEnvironment;
  connection: ConnectionState;
  macOnline: boolean;
  error?: string;
  presence?: Presence;
  metric?: MetricFrame;
  metricHistory: MetricFrame[];
  features: RemoteFeature[];
  utilities: UtilityAction[];
  members: RemoteMember[];
  audit: AuditEvent[];
  commandResults: CommandResult[];
  pairingRepairRequired: boolean;
  utilityStates: Record<string, unknown>;
  artifacts: RemoteArtifact[];
  artifactDownloads: Record<string, ArtifactDownload>;
  liveData: Partial<Record<SnapshotSection, unknown>>;
  liveActivity: ReturnType<typeof useLiveActivity>;
  notifications: NotificationPreferences;
  pinnedActions: string[];
  pair(pairingURL: string, displayName: string): Promise<void>;
  removeEnvironment(environmentID: string): Promise<void>;
  selectEnvironment(environmentID: string): Promise<void>;
  prepareCommand(actionID: string, args?: Record<string, unknown>): Promise<PreparedCommand>;
  applyCommand(command: PreparedCommand): Promise<void>;
  createPairing(role: RemoteRole): Promise<{ pairingURL: string; expiresAt: string }>;
  revokeMember(memberID: string): Promise<void>;
  refreshSummary(): Promise<void>;
  setNotifications(value: NotificationPreferences): Promise<void>;
  setPinnedActions(actionIDs: string[]): Promise<void>;
  refreshUtilityState(module: string): Promise<unknown>;
  refreshArtifacts(kind?: RemoteArtifact["kind"]): Promise<RemoteArtifact[]>;
  downloadArtifact(artifact: RemoteArtifact, force?: boolean): Promise<string>;
  refreshLiveData(sections: SnapshotSection[], options?: { processLimit?: number; processQuery?: string; collectionLimit?: number; historyRange?: HistoryRange }): Promise<LiveDataDocument>;
}

const RemoteContext = createContext<RemoteContextValue | null>(null);

export function useRemote(): RemoteContextValue {
  const value = React.use(RemoteContext);
  if (!value) throw new Error("useRemote must be used inside RemoteProvider");
  return value;
}

export function RemoteProvider({ children }: { children: React.ReactNode }) {
  const [environments, setEnvironments] = useState<StoredEnvironment[]>([]);
  const [activeID, setActiveID] = useState<string>();
  const [ready, setReady] = useState(false);
  const [loadFailed, setLoadFailed] = useState(false);
  const [demo, setDemo] = useState(false);
  useEffect(() => {
    let mounted = true;
    void Promise.all([remoteStorage.environments(), remoteStorage.activeEnvironmentID()]).then(([stored, storedActive]) => {
      if (!mounted) return;
      setEnvironments(stored);
      setReady(true);
      setActiveID(stored.find(item => item.environmentID === storedActive)?.environmentID ?? stored[0]?.environmentID);
    }).catch(() => { if (mounted) setLoadFailed(true); });
    return () => {
      mounted = false;
    };
  }, []);

  useEffect(() => {
    const openNotification = (response: Notifications.NotificationResponse | null) => {
      if (!response) return;
      const data = response.notification.request.content.data ?? {};
      const target = notificationTarget(data);
      if (target.environmentID && !environments.some(item => item.environmentID === target.environmentID)) return;
      void Notifications.clearLastNotificationResponseAsync();
      if (target.environmentID) {
        setActiveID(target.environmentID);
        void remoteStorage.setActiveEnvironmentID(target.environmentID);
      }
      if (target.commandID) {
        router.push({ pathname: "/command/[id]", params: {
          id: target.commandID,
          actionID: target.actionID,
          accepted: target.accepted,
          errorCode: target.errorCode,
        } });
      } else {
        router.push({ pathname: "/", params: { alertID: target.alertID } });
      }
    };
    if (!ready) return;
    const subscription = Notifications.addNotificationResponseReceivedListener(openNotification);
    void Notifications.getLastNotificationResponseAsync().then(openNotification);
    return () => subscription.remove();
  }, [ready, environments]);

  const pair = useCallback(async (pairingURL: string, displayName: string) => {
    const environment = await RemoteApi.redeemPairing({
      pairingURL,
      displayName,
      deviceName: Device.deviceName ?? Device.modelName ?? "Mobile device",
      platform: process.env.EXPO_OS === "ios" ? "ios" : process.env.EXPO_OS === "android" ? "android" : "unknown",
    });
    await remoteStorage.saveEnvironment(environment);

    setEnvironments((values) => [...values.filter((value) => value.environmentID !== environment.environmentID), environment]);
    setActiveID(environment.environmentID);
  }, []);

  const removeEnvironment = useCallback(async (environmentID: string) => {
    await remoteStorage.removeEnvironment(environmentID);
    const next = environments.filter((value) => value.environmentID !== environmentID);
    setEnvironments(next);
    if (environmentID === activeID) {
      setActiveID(next[0]?.environmentID);
    }
  }, [activeID, environments]);

  const selectEnvironment = useCallback(async (environmentID: string) => {
    await remoteStorage.setActiveEnvironmentID(environmentID);
    setActiveID(environmentID);
  }, []);

  if (loadFailed) return <Text style={{ color: "white", margin: 60 }}>Unlock your device and reopen MacScope to access saved pairings.</Text>;
  if (!ready) return null;
  const activeEnvironment = environments.find(item => item.environmentID === activeID);
  const session = { environments, activeEnvironment, demo: demo && !activeEnvironment, setDemo, pair, removeEnvironment, selectEnvironment };
  return <RemoteSession key={activeEnvironment?.deviceID ?? (demo ? "demo" : "unpaired")} session={session}>{children}</RemoteSession>;
}

type Session = Pick<RemoteContextValue, "environments" | "activeEnvironment" | "demo" | "setDemo" | "pair" | "removeEnvironment" | "selectEnvironment">;

function RemoteSession({ children, session }: { children: React.ReactNode; session: Session }) {
  const { environments, activeEnvironment, demo, setDemo, pair, removeEnvironment, selectEnvironment } = session;
  const activeID = activeEnvironment?.environmentID;
  const approvals = useRef(new Map<string, PreparedCommand>());
  const approval = useCallback((id?: string) => id ? approvals.current.get(id) : undefined, []);
  const [connection, setConnection] = useState<ConnectionState>("offline");
  const [error, setError] = useState<string>();
  const [presence, setPresence] = useState<Presence>();
  const [metricHistory, setMetricHistory] = useState<MetricFrame[]>(() => {
    const now = Date.now();
    return demo ? Array.from({ length: 60 }, (_, i) => demoMetric(now - (59 - i) * 1000)) : [];
  });
  const [features, setFeatures] = useState<RemoteFeature[]>([]);
  const [utilities, setUtilities] = useState<UtilityAction[]>(demo ? demoTools : []);
  const [members, setMembers] = useState<RemoteMember[]>([]);
  const [audit, setAudit] = useState<AuditEvent[]>([]);
  const [commandResults, setCommandResults] = useState<CommandResult[]>([]);
  const [pairingRepairRequired, setPairingRepairRequired] = useState(false);
  const [utilityStates, setUtilityStates] = useState<Record<string, unknown>>(() => demo ? demoStates(Date.now()) : {});
  const [artifacts, setArtifacts] = useState<RemoteArtifact[]>([]);
  const [artifactDownloads, setArtifactDownloads] = useState<Record<string, ArtifactDownload>>({});
  const [liveData, setLiveData] = useState<Partial<Record<SnapshotSection, unknown>>>(() => demo ? demoSnapshot().data : {});
  const [notifications, setNotificationState] = useState<NotificationPreferences>({
    alerts: false,
    presence: false,
    commands: false,
  });
  const [pinnedActions, setPinnedActionsState] = useState<string[]>(DEFAULT_PINNED_ACTIONS);
  const preferences = useRef(notifications);
  const pushRegistered = useRef(false);
  const registration = useRef(Promise.resolve());
  const lastOnline = useRef<boolean | undefined>(undefined);
  const socketRef = useRef<WebSocket | null>(null);
  const apiRef = useRef<RemoteApi | null>(null);
  const reconnectTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const reconnectAttempt = useRef(0);
  const shouldConnect = useRef(true);
  const connectRef = useRef<(environment: StoredEnvironment) => void>(() => {});
  const pendingResolvers = useRef(
    new Map<string, { resolve: (value: PreparedCommand) => void; reject: (reason: Error) => void; timeout: ReturnType<typeof setTimeout> }>(),
  );
  const stateResolvers = useRef(new Map<string, PendingResolver<unknown>>());
  const artifactListResolvers = useRef(new Map<string, PendingResolver<RemoteArtifact[]>>());
  const artifactChunkResolvers = useRef(new Map<string, PendingResolver<ArtifactChunk>>());
  const artifactDownloadsRef = useRef<Record<string, ArtifactDownload>>({});
  const artifactDownloadPromises = useRef(new Map<string, Promise<string>>());
  const snapshotResolvers = useRef(new Map<string, PendingResolver<LiveDataDocument>>());

  const macOnline = connection === "online" && presence?.online === true;
  const liveActivity = useLiveActivity(pairingRepairRequired ? undefined : activeID, macOnline, metricHistory.at(-1));
  const generation = useRef(0);

  useEffect(() => {
    if (!demo) return;
    const timer = setInterval(() => setMetricHistory(items => [...items.slice(-59), demoMetric(Date.now())]), 1000);
    return () => clearInterval(timer);
  }, [demo]);

  const send = useCallback((kind: string, payload: Record<string, unknown> | unknown[], id = newUUID()) => {
    const socket = socketRef.current;
    if (!socket || socket.readyState !== WebSocket.OPEN) throw new Error("The Mac is offline. Nothing was queued.");
    const envelope: WireEnvelope = {
      schemaVersion: 1,
      id,
      kind,
      sentAt: new Date().toISOString(),
      environmentID: activeID,
      payload,
    };
    const value = JSON.stringify(envelope);
    if (new TextEncoder().encode(value).byteLength > 64 * 1024) throw new Error("The command exceeds the 64 KiB limit.");
    socket.send(value);
  }, [activeID]);

  const refreshSummary = useCallback(async () => {
    if (!apiRef.current || !activeEnvironment || activeEnvironment.role !== "owner") {
      setMembers([]);
      setAudit([]);
      return;
    }
    const summary: EnvironmentSummary = await apiRef.current.summary();
    setMembers(summary.members);
    setAudit(summary.audit);
  }, [activeEnvironment]);

  const handleEnvelope = useCallback((event: MessageEvent<string>) => {
    let envelope: WireEnvelope;
    try {
      envelope = JSON.parse(event.data) as WireEnvelope;
      if (envelope.schemaVersion !== 1) throw new Error("Unsupported protocol version");
    } catch {
      setError("The relay sent an invalid protocol message.");
      return;
    }
    if (process.env.EXPO_OS === "android") {
      const online = (envelope.payload as Partial<Presence>).online;
      const changed = lastOnline.current !== undefined && lastOnline.current !== online;
      if (envelope.kind === "presence") lastOnline.current = online;
      const { alerts, presence, commands } = preferences.current;
      const title = envelope.kind === "alert" && alerts ? "Mac usage alert"
        : envelope.kind === "command_result" && commands ? "Command result available"
        : envelope.kind === "presence" && presence && changed ? (online ? "Mac online" : "Mac offline") : undefined;
      if (title && !pushRegistered.current) void Notifications.scheduleNotificationAsync({
        content: { title, sound: false, data: { environmentID: envelope.environmentID } },
        trigger: { channelId: "macscope-alerts" },
      }).catch(() => setError("Could not display a notification."));
    }
    switch (envelope.kind) {
      case "presence":
        setPresence(envelope.payload as unknown as Presence);
        break;
      case "metric_frame": {
        const frame = envelope.payload as unknown as MetricFrame;
        setMetricHistory((values) => [...values, frame].slice(-60));
        break;
      }
      case "feature_states":
        setFeatures(envelope.payload as unknown as RemoteFeature[]);
        break;
      case "utility_catalog":
        setUtilities(envelope.payload as unknown as UtilityAction[]);
        break;
      case "utility_state": {
        const payload = envelope.payload as Record<string, unknown>;
        const module = String(payload.module ?? "");
        if (module) setUtilityStates((values) => ({ ...values, [module]: payload.state }));
        settleResolver(stateResolvers.current, envelope.id, payload.state);
        break;
      }
      case "artifact_list": {
        const values = envelope.payload as unknown as RemoteArtifact[];
        setArtifacts(values);
        settleResolver(artifactListResolvers.current, envelope.id, values);
        break;
      }
      case "artifact_chunk":
        settleResolver(artifactChunkResolvers.current, envelope.id, envelope.payload as unknown as ArtifactChunk);
        break;
      case "snapshot": {
        const document = envelope.payload as unknown as LiveDataDocument;
        setLiveData((values) => ({ ...values, ...document.data }));
        settleResolver(snapshotResolvers.current, envelope.id, document);
        break;
      }
      case "command_prepared": {
        const prepared = normalizePrepared(envelope.payload as Record<string, unknown>);
        const resolver = pendingResolvers.current.get(envelope.id.toLowerCase());
        if (resolver) {
          clearTimeout(resolver.timeout);
          pendingResolvers.current.delete(envelope.id.toLowerCase());
          approvals.current.clear();
          approvals.current.set(prepared.commandID, prepared);
          resolver.resolve(prepared);
        }
        break;
      }
      case "command_result": {
        const result = envelope.payload as unknown as CommandResult;
        setCommandResults((values) => [result, ...values.filter((value) => value.commandID !== result.commandID)].slice(0, 50));
        void Haptics.notificationAsync(result.accepted ? Haptics.NotificationFeedbackType.Success : Haptics.NotificationFeedbackType.Error);
        break;
      }
      case "error": {
        const payload = envelope.payload as Record<string, unknown>;
        const message = String(payload.message ?? "The remote request failed.");
        const resolver = pendingResolvers.current.get(envelope.id.toLowerCase());
        if (resolver) {
          clearTimeout(resolver.timeout);
          pendingResolvers.current.delete(envelope.id.toLowerCase());
          resolver.reject(new Error(message));
        }
        rejectResolver(stateResolvers.current, envelope.id, message);
        rejectResolver(artifactListResolvers.current, envelope.id, message);
        rejectResolver(artifactChunkResolvers.current, envelope.id, message);
        rejectResolver(snapshotResolvers.current, envelope.id, message);
        setError(message);
        break;
      }
    }
  }, []);

  const disconnect = useCallback(() => {
    generation.current++;
    approvals.current.clear();
    if (reconnectTimer.current) clearTimeout(reconnectTimer.current);
    reconnectTimer.current = null;
    const socket = socketRef.current;
    socketRef.current = null;
    if (socket && socket.readyState < WebSocket.CLOSING) socket.close(1000, "Client disconnect");
    for (const pending of pendingResolvers.current.values()) {
      clearTimeout(pending.timeout);
      pending.reject(new Error("The live connection closed before the Mac responded."));
    }
    pendingResolvers.current.clear();
    rejectResolvers(stateResolvers.current, "The live connection closed before the Mac responded.");
    rejectResolvers(artifactListResolvers.current, "The live connection closed before the Mac responded.");
    rejectResolvers(artifactChunkResolvers.current, "The live connection closed before the Mac responded.");
    rejectResolvers(snapshotResolvers.current, "The live connection closed before the Mac responded.");
  }, []);

  const connect = useCallback(async (environment: StoredEnvironment) => {
    disconnect();
    if (!shouldConnect.current) return;
    setConnection(reconnectAttempt.current > 0 ? "reconnecting" : "connecting");
    setError(undefined);
    setPairingRepairRequired(false);
    const attempt = generation.current;
    const api = apiRef.current ??= new RemoteApi(environment, async (tokens) => {
      await remoteStorage.rotateTokens(environment, tokens);
    });
    try {
      const ticket = await api.webSocketTicket();
      if (generation.current !== attempt) return;
      const socket = new WebSocket(webSocketURL(environment.relayURL, ticket.ticket));
      socketRef.current = socket;
      socket.onopen = () => {
        if (socketRef.current !== socket) {
          socket.close(1000, "Superseded connection");
          return;
        }
        reconnectAttempt.current = 0;
        setConnection("online");
        setError(undefined);
        send("subscribe_metrics", {});
        void refreshSummary().catch(() => setError("Could not load members. Reopen Settings to retry."));
      };
      socket.onmessage = event => { if (socketRef.current === socket) handleEnvelope(event); };
      socket.onerror = () => { if (socketRef.current === socket) setError("The live connection encountered a network error."); };
      socket.onclose = (event) => {
        if (socketRef.current !== socket) return;
        disconnect();
        setConnection("offline");
        setPresence((value) => (value ? { ...value, online: false } : value));
        if (shouldConnect.current && event.code !== 4003) {
          reconnectAttempt.current += 1;
          const delay = reconnectDelay(reconnectAttempt.current);
          setConnection("reconnecting");
          reconnectTimer.current = setTimeout(() => connectRef.current(environment), delay);
        } else if (event.code === 4003) {
          setError("This device session was revoked.");
          setPairingRepairRequired(true);
        }
      };
    } catch (reason) {
      if (generation.current !== attempt) return;
      setConnection("error");
      setError(reason instanceof Error ? reason.message : "Could not connect to MacScope.");
      const repairRequired = reason instanceof RemoteApiError && reason.status === 401 && ["invalid_refresh", "refresh_reused"].includes(reason.code);
      setPairingRepairRequired(repairRequired);
      if (shouldConnect.current && !repairRequired) {
        reconnectAttempt.current += 1;
        const delay = reconnectDelay(reconnectAttempt.current);
        reconnectTimer.current = setTimeout(() => connectRef.current(environment), delay);
      }
    }
  }, [disconnect, handleEnvelope, refreshSummary, send]);

  useEffect(() => {
    connectRef.current = (environment) => void connect(environment);
  }, [connect]);

  useEffect(() => {
    shouldConnect.current = true;
    if (activeEnvironment) void connect(activeEnvironment);
    return () => { shouldConnect.current = false; disconnect(); };
  }, [activeEnvironment, connect, disconnect]);

  useEffect(() => {
    if (!activeID) return;
    void remoteStorage.notificationPreferences(activeID).then(value => {
      preferences.current = value;
      setNotificationState(value);
    }).catch(() => setError("Unable to read notification settings."));
    void remoteStorage.pinnedActions(activeID).then(setPinnedActionsState).catch(() => {});
  }, [activeID]);

  useEffect(() => NetInfo.addEventListener((state) => {
    if (!state.isConnected) {
      setConnection("offline");
      disconnect();
    } else if (activeEnvironment && !socketRef.current) {
      void connect(activeEnvironment);
    }
  }), [activeEnvironment, connect, disconnect]);

  useEffect(() => {
    const subscription = AppState.addEventListener("change", (state) => {
      if (state === "active" && activeEnvironment && !socketRef.current) void connect(activeEnvironment);
    });
    return () => subscription.remove();
  }, [activeEnvironment, connect]);

  const prepareCommand = useCallback((actionID: string, args: Record<string, unknown> = {}) => {
    if (demo) {
      approvals.current.clear();
      const command: PreparedCommand = {
        schemaVersion: 1, commandID: newUUID(), approvalToken: "", actionID,
        title: "Simulate action", summary: "Demo only. No command will leave this device.",
        risk: "mutation", requiresDeviceAuthentication: false,
        confirmation: [actionID, ...Object.entries(args).map(([key, value]) => key + " = " + value)].join("\n"),
        expiresAt: new Date(Date.now() + 120000).toISOString(),
      };
      approvals.current.set(command.commandID, command);
      return Promise.resolve(command);
    }
    if (!macOnline) return Promise.reject(new Error("The Mac is offline. Nothing was queued."));
    if (activeEnvironment?.role === "viewer") return Promise.reject(new Error("Viewer access is read-only."));
    const commandID = newUUID();
    const envelopeID = newUUID();
    return new Promise<PreparedCommand>((resolve, reject) => {
      const timeout = setTimeout(() => {
        pendingResolvers.current.delete(envelopeID);
        reject(new Error("The Mac did not prepare the command before it expired."));
      }, 12_000);
      pendingResolvers.current.set(envelopeID, { resolve, reject, timeout });
      try {
        send("command_prepare", {
          schemaVersion: 1,
          commandID,
          actorID: activeEnvironment?.memberID ?? "unknown",
          role: activeEnvironment?.role ?? "viewer",
          actionID,
          arguments: args,
          // A device-authentication prompt can easily outlive a 15-second
          // request window, especially on Simulator or after the first Face ID
          // enrollment. Keep the Mac-side approval lifetime (two minutes) as
          // the source of truth so a freshly prepared command does not arrive
          // at the confirmation sheet already expired.
          expiresAt: new Date(Date.now() + 120_000).toISOString(),
        }, envelopeID);
      } catch (reason) {
        clearTimeout(timeout);
        pendingResolvers.current.delete(envelopeID);
        reject(reason);
      }
    });
  }, [activeEnvironment, demo, macOnline, send]);

  const applyCommand = useCallback(async (command: PreparedCommand) => {
    if (approvals.current.get(command.commandID) !== command) throw new Error("Prepare this action again on the current Mac.");
    approvals.current.delete(command.commandID);
    if (!(Date.parse(command.expiresAt) > Date.now())) throw new Error("The approval expired. Prepare the action again.");
    if (demo) {
      const result: CommandResult = { schemaVersion: 1, commandID: command.commandID, actionID: command.actionID,
        accepted: true, completedAt: new Date().toISOString(), result: { demo: true } };
      setCommandResults(items => [result, ...items].slice(0, 50));
      return;
    }
    send("command_apply", {
      schemaVersion: 1,
      commandID: command.commandID,
      approvalToken: command.approvalToken,
      confirmation: command.confirmation,
      expiresAt: new Date(Date.now() + 60_000).toISOString(),
    });
  }, [demo, send]);

  const createPairing = useCallback(async (role: RemoteRole) => {
    if (!apiRef.current) throw new Error("Connect to the relay first.");
    return apiRef.current.createPairing(role);
  }, []);

  const revokeMember = useCallback(async (memberID: string) => {
    if (!apiRef.current) throw new Error("Connect to the relay first.");
    await apiRef.current.revokeMember(memberID);
    await refreshSummary();
  }, [refreshSummary]);

  // Keep automatic renewals ordered with manual opt-outs. A failed token
  // request must never silently erase a working registration on the relay.
  const registerPush = useCallback((next?: NotificationPreferences, deviceToken?: Notifications.DevicePushToken) => {
    const run = registration.current.then(async () => {
      const api = apiRef.current;
      if (!api || !activeID || !shouldConnect.current) return;
      const value = next ?? preferences.current;
      const enabled = value.alerts || value.presence || value.commands;
      if (!next && !enabled) return;
      if (enabled) await requestNotifications(!!next);
      const token = enabled ? await pushToken(deviceToken) : undefined;
      if (enabled && !token) throw new Error("Remote notifications require a physical device.");
      await api.updatePush(token, value);
      pushRegistered.current = !!token;
      if (next) {
        preferences.current = value;
        await remoteStorage.setNotificationPreferences(activeID, value);
        setNotificationState(value);
      }
    });
    registration.current = run.catch(() => {});
    return run;
  }, [activeID]);

  const setNotifications = useCallback(async (value: NotificationPreferences) => {
    if (!apiRef.current || !activeID) throw new Error("Connect to your Mac first.");
    await registerPush(value);
  }, [activeID, registerPush]);

  useEffect(() => {
    if (!activeID || connection !== "online" || !(notifications.alerts || notifications.presence || notifications.commands)) return;
    const renew = (token?: Notifications.DevicePushToken) => {
      void registerPush(undefined, token).catch(() => {
        setError("Could not refresh push notifications. Check notification permissions and reconnect.");
      });
    };
    if (!pushRegistered.current) renew();
    const sub = Notifications.addPushTokenListener(renew);
    const foreground = AppState.addEventListener("change", state => {
      if (state === "active") renew();
    });
    return () => { sub.remove(); foreground.remove(); };
  }, [activeID, connection, notifications, registerPush]);

  const setPinnedActions = useCallback(async (actionIDs: string[]) => {
    const normalized = Array.from(new Set(actionIDs)).slice(0, 6);
    setPinnedActionsState(normalized);
    if (activeID) {
      await remoteStorage.setPinnedActions(activeID, normalized);
    }
  }, [activeID]);

  const requestUtilityState = useCallback((module: string) => requestReply(
    stateResolvers.current,
    send,
    "utility_state_request",
    { module },
  ), [send]);

  const refreshUtilityState = useCallback(async (module: string) => {
    if (demo) return;
    const state = await requestUtilityState(module);
    setUtilityStates((values) => ({ ...values, [module]: state }));
    return state;
  }, [demo, requestUtilityState]);

  const refreshArtifacts = useCallback(async (kind?: RemoteArtifact["kind"]) => {
    if (demo) return [];
    const values = await requestReply(
      artifactListResolvers.current,
      send,
      "artifact_list_request",
      kind ? { kind } : {},
    );
    setArtifacts(values);
    return values;
  }, [demo, send]);

  const downloadArtifact = useCallback((artifact: RemoteArtifact, force = false): Promise<string> => {
    const updateDownload = (value: ArtifactDownload) => {
      artifactDownloadsRef.current = { ...artifactDownloadsRef.current, [artifact.id]: value };
      setArtifactDownloads(artifactDownloadsRef.current);
    };
    const existing = artifactDownloadsRef.current[artifact.id]?.uri;
    if (existing && !force) return Promise.resolve(existing);
    const inFlight = artifactDownloadPromises.current.get(artifact.id);
    if (inFlight) return inFlight;

    const task = (async () => {
      updateDownload({ progress: 0, downloading: true });
      const directory = new Directory(Paths.cache, "macscope-remote-artifacts");
      if (!directory.exists) directory.create({ intermediates: true });
      const safeName = artifact.name.replace(/[^a-zA-Z0-9._-]+/g, "-");
      const file = new File(directory, `${artifact.id.slice(0, 12)}-${safeName}`);
      if (file.exists) file.delete();
      file.create({ intermediates: true });
      let offset = 0;
      while (offset < artifact.byteCount) {
        const chunk = await requestReply(
          artifactChunkResolvers.current,
          send,
          "artifact_read_request",
          { id: artifact.id, offset, length: 32 * 1024 },
          20_000,
        );
        file.write(chunk.base64, { encoding: EncodingType.Base64, append: offset > 0 });
        offset += chunk.byteCount;
        updateDownload({ progress: Math.min(offset / Math.max(artifact.byteCount, 1), 1), downloading: !chunk.endOfFile });
        if (chunk.endOfFile || chunk.byteCount === 0) break;
      }
      const downloadedSize = file.size;
      if (downloadedSize !== artifact.byteCount) {
        file.delete();
        throw new Error(`The downloaded capture failed its size check (${downloadedSize} of ${artifact.byteCount} bytes).`);
      }
      updateDownload({ uri: file.uri, progress: 1, downloading: false });
      return file.uri;
    })().catch((reason) => {
      const message = reason instanceof Error ? reason.message : "The artifact could not be downloaded.";
      updateDownload({ progress: 0, downloading: false, error: message });
      throw reason;
    }).finally(() => {
      artifactDownloadPromises.current.delete(artifact.id);
    });
    artifactDownloadPromises.current.set(artifact.id, task);
    return task;
  }, [send]);

  const refreshLiveData = useCallback(async (sections: SnapshotSection[], options: { processLimit?: number; processQuery?: string; collectionLimit?: number; historyRange?: HistoryRange } = {}) => {
    if (demo) {
      const document = demoSnapshot(options.processQuery, options.historyRange ?? "1h");
      setLiveData(current => ({
        ...current,
        ...(sections.includes("processes") ? { processes: document.data.processes } : {}),
        ...(sections.includes("history") ? { history: document.data.history } : {}),
      }));
      return document;
    }
    const document = await requestReply(
      snapshotResolvers.current,
      send,
      "snapshot_request",
      {
        sections,
        processLimit: options.processLimit ?? 100,
        collectionLimit: options.collectionLimit ?? 150,
        ...(options.processQuery ? { processQuery: options.processQuery } : {}),
        ...(options.historyRange ? { historyRange: options.historyRange } : {}),
      },
      20_000,
    );
    setLiveData((values) => ({ ...values, ...document.data }));
    return document;
  }, [demo, send]);

  const value = useMemo<RemoteContextValue>(() => ({
    demo, setDemo, approval,
    environments,
    activeEnvironment: demo ? demoMac : activeEnvironment,
    connection: demo ? "online" : connection,
    macOnline: demo || macOnline,
    error,
    presence,
    metric: metricHistory.at(-1),
    metricHistory,
    features,
    utilities,
    members,
    audit,
    commandResults,
    pairingRepairRequired,
    utilityStates,
    artifacts,
    artifactDownloads,
    liveData,
    liveActivity,
    notifications,
    pinnedActions,
    pair,
    removeEnvironment,
    selectEnvironment,
    prepareCommand,
    applyCommand,
    createPairing,
    revokeMember,
    refreshSummary,
    setNotifications,
    setPinnedActions,
    refreshUtilityState,
    refreshArtifacts,
    downloadArtifact,
    refreshLiveData,
  }), [
    demo, setDemo, approval, environments, activeEnvironment, connection, macOnline, error, presence, metricHistory, features, utilities,
    members, audit, commandResults, pairingRepairRequired, utilityStates, artifacts, artifactDownloads, liveData, liveActivity, notifications, pinnedActions, pair, removeEnvironment, selectEnvironment,
    prepareCommand, applyCommand, createPairing, revokeMember, refreshSummary, setNotifications, setPinnedActions,
    refreshUtilityState, refreshArtifacts, downloadArtifact, refreshLiveData,
  ]);

  return <RemoteContext value={value}>{children}</RemoteContext>;
}

interface PendingResolver<T> {
  resolve(value: T): void;
  reject(reason: Error): void;
  timeout: ReturnType<typeof setTimeout>;
}

function requestReply<T>(
  resolvers: Map<string, PendingResolver<T>>,
  send: (kind: string, payload: Record<string, unknown> | unknown[], id?: string) => void,
  kind: string,
  payload: Record<string, unknown>,
  timeoutMilliseconds = 12_000,
): Promise<T> {
  const envelopeID = newUUID();
  return new Promise<T>((resolve, reject) => {
    const timeout = setTimeout(() => {
      resolvers.delete(envelopeID);
      reject(new Error("The Mac did not respond before the request expired."));
    }, timeoutMilliseconds);
    resolvers.set(envelopeID, { resolve, reject, timeout });
    try { send(kind, payload, envelopeID); }
    catch (reason) {
      clearTimeout(timeout);
      resolvers.delete(envelopeID);
      reject(reason instanceof Error ? reason : new Error("The request could not be sent."));
    }
  });
}

function settleResolver<T>(resolvers: Map<string, PendingResolver<T>>, id: string, value: T): void {
  const key = id.toLowerCase();
  const resolver = resolvers.get(key);
  if (!resolver) return;
  clearTimeout(resolver.timeout);
  resolvers.delete(key);
  resolver.resolve(value);
}

function rejectResolver<T>(resolvers: Map<string, PendingResolver<T>>, id: string, message: string): void {
  const key = id.toLowerCase();
  const resolver = resolvers.get(key);
  if (!resolver) return;
  clearTimeout(resolver.timeout);
  resolvers.delete(key);
  resolver.reject(new Error(message));
}

function rejectResolvers<T>(resolvers: Map<string, PendingResolver<T>>, message: string): void {
  for (const resolver of resolvers.values()) {
    clearTimeout(resolver.timeout);
    resolver.reject(new Error(message));
  }
  resolvers.clear();
}

async function requestNotifications(prompt: boolean) {
  if (process.env.EXPO_OS === "android") {
    await Notifications.setNotificationChannelAsync("macscope-alerts", {
      name: "MacScope alerts",
      importance: Notifications.AndroidImportance.HIGH,
      sound: "default",
      vibrationPattern: [0, 250, 250, 250],
    });
  }
  const current = await Notifications.getPermissionsAsync();
  const permission = current.status === "granted" || !prompt ? current : await Notifications.requestPermissionsAsync();
  if (permission.status !== "granted") throw new Error("Enable notifications in your device settings and try again.");
}

async function pushToken(devicePushToken?: Notifications.DevicePushToken): Promise<string | undefined> {
  if (!Device.isDevice) return undefined;
  const projectId = Constants.expoConfig?.extra?.eas?.projectId as string | undefined;
  if (!projectId || projectId.startsWith("replace-")) return undefined;
  return (await Notifications.getExpoPushTokenAsync({ projectId, devicePushToken })).data;
}

function normalizePrepared(payload: Record<string, unknown>): PreparedCommand {
  return {
    schemaVersion: 1,
    commandID: String(payload.commandID).toLowerCase(),
    approvalToken: String(payload.approvalToken),
    actionID: String(payload.actionID ?? "macos.feature"),
    title: typeof payload.title === "string" ? payload.title : undefined,
    summary: typeof payload.summary === "string" ? payload.summary : typeof payload.warning === "string" ? payload.warning : undefined,
    risk: isRisk(payload.risk) ? payload.risk : "sensitive",
    confirmation: String(payload.confirmation),
    expiresAt: String(payload.expiresAt),
    requiresDeviceAuthentication: payload.requiresDeviceAuthentication === true,
    warning: typeof payload.warning === "string" ? payload.warning : undefined,
    restartEffect: typeof payload.restartEffect === "string" ? payload.restartEffect : undefined,
  };
}

function isRisk(value: unknown): value is PreparedCommand["risk"] {
  return value === "read_only" || value === "mutation" || value === "sensitive" || value === "destructive";
}
