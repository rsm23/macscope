import { useSafeAreaInsets } from "react-native-safe-area-context";
import { useRouter } from "expo-router";
import React, { useEffect, useState } from "react";
import { Alert, Linking, Pressable, ScrollView, Text, View, useWindowDimensions, type DimensionValue } from "react-native";
import { useRemote } from "@/remote/remote-provider";
import type { HistoryPayload, HistoryRange, UtilityAction } from "@/remote/types";
import { ActionButton, Card, EmptyState, InlineNotice, MetricBar, SectionLabel, StatusPill } from "@/ui/primitives";
import { palette, useTheme } from "@/ui/theme";

type TrendRange = "1m" | HistoryRange;
type TrendMetricKey = "cpu.total" | "memory.percent" | "power.system" | "thermal.hottest";

const TREND_RANGES: { id: TrendRange; label: string }[] = [
  { id: "1m", label: "Live 1m" },
  { id: "1h", label: "1h" },
  { id: "6h", label: "6h" },
  { id: "24h", label: "24h" },
];

const TREND_METRICS: { id: TrendMetricKey; label: string; color: string; max: number; unit: string }[] = [
  { id: "cpu.total", label: "CPU", color: palette.cyan, max: 100, unit: "%" },
  { id: "memory.percent", label: "Mem", color: palette.blue, max: 100, unit: "%" },
  { id: "power.system", label: "Power", color: palette.amber, max: 80, unit: "W" },
  { id: "thermal.hottest", label: "Temp", color: palette.red, max: 110, unit: "°C" },
];

export default function OverviewScreen() {
  const remote = useRemote();
  const insets = useSafeAreaInsets();
  const router = useRouter();
  const theme = useTheme();
  const { width } = useWindowDimensions();
  const columns = width >= 700 ? 3 : 2;
  const metric = remote.metric;
  const latestResult = remote.commandResults[0];
  const undo = undoDetails(latestResult?.result);
  const [editingPins, setEditingPins] = useState(false);
  const [trendRange, setTrendRange] = useState<TrendRange>("1m");
  const [trendMetric, setTrendMetric] = useState<TrendMetricKey>("cpu.total");
  const [loadingHistory, setLoadingHistory] = useState(false);

  const canWrite = remote.activeEnvironment?.role === "operator" || remote.activeEnvironment?.role === "owner";
  const { refreshLiveData, macOnline } = remote;

  const selectTrendRange = (nextRange: TrendRange) => {
    setTrendRange(nextRange);
    if (nextRange === "1m" || !macOnline) return;
    setLoadingHistory(true);
    void refreshLiveData(["history"], { historyRange: nextRange })
      .catch(() => {})
      .finally(() => setLoadingHistory(false));
  };

  useEffect(() => {
    if (trendRange === "1m" || !macOnline) return;
    void refreshLiveData(["history"], { historyRange: trendRange }).catch(() => {});
  }, [trendRange, macOnline, remote.activeEnvironment?.environmentID, refreshLiveData]);

  const prepareUndo = async () => {
    if (!undo) return;
    const command = await remote.prepareCommand("macos.undo", {
      undo_token: undo.token,
      undo_confirmation: undo.confirmation,
    });
    router.push({ pathname: "/confirm", params: { id: command.commandID } });
  };

  const triggerQuickAction = async (action: UtilityAction) => {
    const hasRequiredFields = Object.values(action.arguments).some((description) => !description.toLowerCase().includes("optional"));
    if (hasRequiredFields) {
      router.push({ pathname: "/utility/[id]", params: { id: action.id } });
      return;
    }
    try {
      const command = await remote.prepareCommand(`utility.${action.id}`, {});
      router.push({ pathname: "/confirm", params: { id: command.commandID } });
    } catch (reason) {
      Alert.alert("Action unavailable", reason instanceof Error ? reason.message : "Could not prepare command.");
    }
  };

  const togglePin = (actionID: string) => {
    const exists = remote.pinnedActions.includes(actionID);
    const next = exists
      ? remote.pinnedActions.filter((id) => id !== actionID)
      : [...remote.pinnedActions, actionID].slice(0, 6);
    void remote.setPinnedActions(next);
  };

  if (!remote.activeEnvironment) {
    return (
      <ScrollView contentInsetAdjustmentBehavior="never" contentContainerStyle={{ padding: 18, paddingTop: insets.top + 18, gap: 22, flexGrow: 1, justifyContent: "center" }}>
        <View style={{ gap: 12 }}>
          <Text style={{ color: theme.accent, fontWeight: "800", letterSpacing: 2 }}>MACSCOPE REMOTE</Text>
          <Text style={{ color: theme.text, fontSize: 36, fontWeight: "900" }}>Pair your Mac</Text>
          <Text style={{ color: theme.secondary, fontSize: 17, lineHeight: 25 }}>On your Mac, open MacScope → Settings → Remote control. Enable remote access and create a one-time QR code.</Text>
        </View>
        <ActionButton title="Scan QR or paste a link" onPress={() => router.push("/pair")} />
        <ActionButton title="Explore demo" secondary onPress={() => remote.setDemo(true)} />
        <Text style={{ color: theme.secondary, textAlign: "center" }}>The demo uses sample data. Your Mac stays disconnected.</Text>
        <Text accessibilityRole="link" onPress={() => void Linking.openURL("https://macscope.seifelmoulouk.com/#download-status")} style={{ color: theme.accent, textAlign: "center", padding: 10 }}>Get MacScope for macOS</Text>
      </ScrollView>
    );
  }

  const allowedUtilities = remote.utilities.filter((item) => item.allowed);
  const pinnedUtilityObjects = remote.pinnedActions
    .map((id) => allowedUtilities.find((item) => item.id === id))
    .filter((item): item is UtilityAction => Boolean(item));

  const activeTrendSpec = TREND_METRICS.find((item) => item.id === trendMetric) ?? TREND_METRICS[0]!;
  const historyDoc = remote.liveData.history as HistoryPayload | undefined;
  const trendBars: { key: string; value: number }[] =
    trendRange === "1m"
      ? remote.metricHistory.map((frame, index) => ({
          key: `${frame.timestamp}-${index}`,
          value:
            trendMetric === "cpu.total"
              ? frame.cpuPercent
              : trendMetric === "memory.percent"
                ? frame.memoryPercent
                : trendMetric === "power.system"
                  ? frame.systemPowerWatts ?? 0
                  : frame.hottestSensorCelsius ?? 0,
        }))
      : (historyDoc?.series?.[trendMetric] ?? []).map((point, index) => ({
          key: `${point.timestamp}-${index}`,
          value: point.avg,
        }));

  const maxObserved = Math.max(activeTrendSpec.max, ...trendBars.map((item) => item.value), 1);
  const peakValue = trendBars.length ? Math.max(...trendBars.map((item) => item.value)) : undefined;
  const avgValue = trendBars.length ? trendBars.reduce((acc, item) => acc + item.value, 0) / trendBars.length : undefined;

  return (
    <ScrollView contentInsetAdjustmentBehavior="never" contentContainerStyle={{ padding: 18, paddingTop: insets.top + 20, gap: 22, paddingBottom: 48 }}>
      <Card style={{ backgroundColor: theme.dark ? "#0D2732" : "#E5FAFA" }}>
        <View style={{ flexDirection: "row", alignItems: "flex-start", justifyContent: "space-between", gap: 12, paddingRight: insets.top === 0 && process.env.EXPO_OS === "ios" ? 64 : 0 }}>
          <View style={{ flex: 1, gap: 5 }}>
            <Text selectable style={{ color: theme.text, fontSize: 24, fontWeight: "900", letterSpacing: -0.6 }}>
              {remote.presence?.macName ?? remote.activeEnvironment.displayName}
            </Text>
            <Text selectable style={{ color: theme.secondary, fontSize: 13 }}>
              {remote.activeEnvironment.role.toUpperCase()} · {remote.demo ? "Sample data" : remote.presence?.appVersion ?? "Waiting for MacScope"}
            </Text>
          </View>
          <StatusPill online={remote.macOnline} label={remote.demo ? "Demo" : remote.macOnline ? "Mac online" : remote.connection === "online" ? "Mac offline" : remote.connection} />
        </View>
        {remote.error ? <Text selectable style={{ color: palette.red, fontSize: 13 }}>{remote.error}</Text> : null}
      </Card>

      {remote.demo ? <ActionButton title="Exit demo" secondary onPress={() => remote.setDemo(false)} /> : null}
      {remote.pairingRepairRequired ? (
        <View style={{ gap: 10 }}>
          <InlineNotice title="Pair this Mac again" message="This phone's session was revoked or expired. Create a fresh one-time QR in MacScope; your Mac settings and files are unaffected." tone="warning" />
          <ActionButton title="Scan a new pairing QR" onPress={() => router.push("/pair")} />
        </View>
      ) : null}

      {remote.environments.length > 1 ? (
        <View style={{ gap: 9 }}>
          <SectionLabel>Macs</SectionLabel>
          <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 9 }}>
            {remote.environments.map((environment) => {
              const selected = environment.environmentID === remote.activeEnvironment?.environmentID;
              return (
                <Pressable key={environment.environmentID} onPress={() => void remote.selectEnvironment(environment.environmentID)} style={{ backgroundColor: selected ? palette.cyan : theme.card, borderColor: theme.border, borderWidth: 1, borderRadius: 14, paddingHorizontal: 14, paddingVertical: 10 }}>
                  <Text style={{ color: selected ? palette.ink : theme.text, fontWeight: "800" }}>{environment.displayName}</Text>
                </Pressable>
              );
            })}
          </ScrollView>
        </View>
      ) : null}

      {metric && (metric.keepAwakeActive || metric.focusTimerActive) ? (
        <Card style={{ borderColor: palette.cyan, borderWidth: 1 }}>
          <View style={{ flexDirection: "row", alignItems: "center", justifyContent: "space-between", gap: 12 }}>
            <View style={{ flex: 1, gap: 4 }}>
              <Text style={{ color: palette.cyan, fontSize: 11, fontWeight: "900", letterSpacing: 1 }}>ACTIVE ON MAC</Text>
              {metric.focusTimerActive ? (
                <Text selectable style={{ color: theme.text, fontSize: 16, fontWeight: "800" }}>
                  ⏱ {metric.focusTimerLabel ?? "Focus timer running"}
                </Text>
              ) : null}
              {metric.keepAwakeActive ? (
                <Text selectable style={{ color: theme.secondary, fontSize: 13 }}>
                  ☕ Keep Awake active{metric.keepAwakeEndsAt ? ` until ${new Date(metric.keepAwakeEndsAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}` : ""}
                </Text>
              ) : null}
            </View>
            {canWrite && metric.keepAwakeActive ? (
              <Pressable
                onPress={() => {
                  const stopAction = allowedUtilities.find((item) => item.id === "power.keep-awake-stop");
                  if (stopAction) void triggerQuickAction(stopAction);
                }}
                style={{ backgroundColor: theme.subtle, borderColor: theme.border, borderWidth: 1, borderRadius: 12, paddingHorizontal: 12, paddingVertical: 8 }}
              >
                <Text style={{ color: theme.text, fontSize: 12, fontWeight: "800" }}>Stop Awake</Text>
              </Pressable>
            ) : null}
          </View>
        </Card>
      ) : null}

      {canWrite && allowedUtilities.length > 0 ? (
        <View style={{ gap: 10 }}>
          <View style={{ flexDirection: "row", alignItems: "center", justifyContent: "space-between" }}>
            <SectionLabel>Quick actions</SectionLabel>
            <Pressable onPress={() => setEditingPins((value) => !value)}>
              <Text style={{ color: palette.cyan, fontWeight: "800", fontSize: 13 }}>{editingPins ? "Done" : "Customize"}</Text>
            </Pressable>
          </View>
          {editingPins ? (
            <Card style={{ gap: 8 }}>
              <Text style={{ color: theme.secondary, fontSize: 12 }}>Pin up to 6 actions to Overview.</Text>
              <View style={{ flexDirection: "row", flexWrap: "wrap", gap: 8 }}>
                {allowedUtilities.slice(0, 18).map((action) => {
                  const pinned = remote.pinnedActions.includes(action.id);
                  return (
                    <Pressable
                      key={action.id}
                      onPress={() => togglePin(action.id)}
                      style={{
                        backgroundColor: pinned ? palette.cyan : theme.subtle,
                        borderColor: pinned ? palette.cyan : theme.border,
                        borderWidth: 1,
                        borderRadius: 12,
                        paddingHorizontal: 12,
                        paddingVertical: 8,
                      }}
                    >
                      <Text style={{ color: pinned ? palette.ink : theme.text, fontSize: 12, fontWeight: "800" }}>
                        {pinned ? "✓ " : "＋ "}
                        {action.title}
                      </Text>
                    </Pressable>
                  );
                })}
              </View>
            </Card>
          ) : (
            <View style={{ flexDirection: "row", flexWrap: "wrap", gap: 10 }}>
              {(pinnedUtilityObjects.length > 0 ? pinnedUtilityObjects : allowedUtilities.slice(0, 4)).map((action) => (
                <Pressable
                  key={action.id}
                  disabled={!remote.macOnline}
                  onPress={() => void triggerQuickAction(action)}
                  style={{
                    width: `${100 / 2 - 2}%`,
                    minWidth: 145,
                    backgroundColor: theme.card,
                    borderColor: theme.border,
                    borderWidth: 1,
                    borderRadius: 16,
                    padding: 14,
                    gap: 4,
                    opacity: remote.macOnline ? 1 : 0.5,
                  }}
                >
                  <Text numberOfLines={1} style={{ color: theme.text, fontSize: 14, fontWeight: "800" }}>{action.title}</Text>
                  <Text numberOfLines={1} style={{ color: theme.secondary, fontSize: 11 }}>{action.module}</Text>
                </Pressable>
              ))}
            </View>
          )}
        </View>
      ) : null}

      {!metric ? (
        <EmptyState title={remote.macOnline ? "Waiting for telemetry" : "Mac unavailable"} message={remote.macOnline ? "The first compact snapshot normally arrives within two seconds." : remote.connection === "online" ? "The phone reached the relay, but MacScope is not connected. Open MacScope on the paired Mac to resume." : "Commands are disabled while offline and are never queued."} />
      ) : (
        <>
          <SectionLabel>Live system</SectionLabel>
          <View style={{ flexDirection: "row", flexWrap: "wrap", gap: 12 }}>
            <MetricCard width={`${100 / columns - 2}%`} label="CPU" value={`${metric.cpuPercent.toFixed(0)}%`} percent={metric.cpuPercent} color={palette.cyan} />
            <MetricCard width={`${100 / columns - 2}%`} label="Memory" value={`${metric.memoryPercent.toFixed(0)}%`} detail={`${formatBytes(metric.memoryUsedBytes)} used`} percent={metric.memoryPercent} color={palette.blue} />
            <MetricCard width={`${100 / columns - 2}%`} label="GPU" value={metric.gpuPercent == null ? "—" : `${metric.gpuPercent.toFixed(0)}%`} percent={metric.gpuPercent ?? 0} color={palette.mint} />
            <MetricCard width={`${100 / columns - 2}%`} label="Thermals" value={metric.hottestSensorCelsius == null ? metric.thermalPressure ?? "—" : `${metric.hottestSensorCelsius.toFixed(0)}°C`} color={palette.amber} />
            <MetricCard width={`${100 / columns - 2}%`} label="Power" value={metric.systemPowerWatts == null ? "—" : `${metric.systemPowerWatts.toFixed(1)} W`} detail={metric.batteryPercent == null ? undefined : `${metric.batteryPercent.toFixed(0)}% battery`} color={palette.amber} />
            <MetricCard width={`${100 / columns - 2}%`} label="Network" value={`↓ ${formatRate(metric.networkDownloadBytesPerSecond)}`} detail={`↑ ${formatRate(metric.networkUploadBytesPerSecond)}`} color={palette.cyan} />
          </View>

          <SectionLabel>Trends & history</SectionLabel>
          <Card style={{ gap: 12 }}>
            <View style={{ flexDirection: "row", justifyContent: "space-between", alignItems: "center", flexWrap: "wrap", gap: 8 }}>
              <View style={{ flexDirection: "row", gap: 6 }}>
                {TREND_METRICS.map((spec) => {
                  const selected = spec.id === trendMetric;
                  return (
                    <Pressable
                      key={spec.id}
                      onPress={() => setTrendMetric(spec.id)}
                      style={{
                        backgroundColor: selected ? spec.color : theme.subtle,
                        borderRadius: 10,
                        paddingHorizontal: 10,
                        paddingVertical: 5,
                      }}
                    >
                      <Text style={{ color: selected ? palette.ink : theme.text, fontSize: 12, fontWeight: "800" }}>{spec.label}</Text>
                    </Pressable>
                  );
                })}
              </View>
              <View style={{ flexDirection: "row", gap: 6 }}>
                {TREND_RANGES.map((item) => {
                  const selected = item.id === trendRange;
                  return (
                    <Pressable
                      key={item.id}
                      onPress={() => selectTrendRange(item.id)}
                      style={{
                        backgroundColor: selected ? theme.text : theme.subtle,
                        borderRadius: 10,
                        paddingHorizontal: 9,
                        paddingVertical: 5,
                      }}
                    >
                      <Text style={{ color: selected ? theme.background : theme.secondary, fontSize: 11, fontWeight: "800" }}>{item.label}</Text>
                    </Pressable>
                  );
                })}
              </View>
            </View>

            {loadingHistory && trendBars.length === 0 ? (
              <Text style={{ color: theme.secondary, fontSize: 12, paddingVertical: 24, textAlign: "center" }}>Loading stored rollups from Mac…</Text>
            ) : trendBars.length === 0 ? (
              <Text style={{ color: theme.secondary, fontSize: 12, paddingVertical: 24, textAlign: "center" }}>No stored rollups for this range yet.</Text>
            ) : (
              <View style={{ height: 92, flexDirection: "row", alignItems: "flex-end", gap: 2 }}>
                {trendBars.map((bar, index) => (
                  <View
                    key={bar.key}
                    style={{
                      flex: 1,
                      minWidth: 2,
                      height: `${Math.max((bar.value / maxObserved) * 100, 3)}%`,
                      backgroundColor: activeTrendSpec.color,
                      borderRadius: 2,
                      opacity: 0.38 + (index / Math.max(trendBars.length, 1)) * 0.62,
                    }}
                  />
                ))}
              </View>
            )}

            <Text selectable style={{ color: theme.secondary, fontSize: 12 }}>
              {avgValue != null && peakValue != null
                ? `Avg ${avgValue.toFixed(1)}${activeTrendSpec.unit} · Peak ${peakValue.toFixed(1)}${activeTrendSpec.unit} · `
                : ""}
              {metric.measuredMetricCount} measured · {metric.degradedMetricCount} unavailable or degraded
            </Text>
          </Card>
        </>
      )}

      {latestResult ? (
        <>
          <SectionLabel>Latest command</SectionLabel>
          <Card>
            <Text selectable style={{ color: latestResult.accepted ? palette.mint : palette.red, fontSize: 12, fontWeight: "900" }}>
              {latestResult.accepted ? "COMPLETED" : "FAILED"}
            </Text>
            <Text selectable style={{ color: theme.text, fontSize: 15, fontWeight: "800" }}>{latestResult.actionID}</Text>
            {latestResult.errorMessage ? <Text selectable style={{ color: palette.red, fontSize: 12 }}>{latestResult.errorMessage}</Text> : null}
            {undo ? <ActionButton title="Review undo" disabled={!remote.macOnline} onPress={() => void prepareUndo().catch(reason => Alert.alert("Undo unavailable", String(reason)))} /> : null}
          </Card>
        </>
      ) : null}
    </ScrollView>
  );
}

function undoDetails(value: unknown): { token: string; confirmation: string } | undefined {
  if (!value || typeof value !== "object" || Array.isArray(value)) return undefined;
  const result = value as Record<string, unknown>;
  return typeof result.undoToken === "string" && typeof result.undoConfirmation === "string"
    ? { token: result.undoToken, confirmation: result.undoConfirmation }
    : undefined;
}

function MetricCard({ width, label, value, detail, percent, color }: { width: DimensionValue; label: string; value: string; detail?: string; percent?: number; color: string }) {
  const theme = useTheme();
  return (
    <Card style={{ width, minWidth: 145 }}>
      <Text selectable style={{ color: theme.secondary, fontSize: 12, fontWeight: "700", textTransform: "uppercase", letterSpacing: 0.8 }}>{label}</Text>
      <Text selectable style={{ color: theme.text, fontSize: 25, fontWeight: "900", fontVariant: ["tabular-nums"] }}>{value}</Text>
      {percent != null ? <MetricBar value={percent} color={color} /> : <View style={{ height: 7 }} />}
      {detail ? <Text selectable style={{ color: theme.secondary, fontSize: 12 }}>{detail}</Text> : null}
    </Card>
  );
}

function formatBytes(value: number): string {
  if (value >= 1024 ** 3) return `${(value / 1024 ** 3).toFixed(1)} GB`;
  if (value >= 1024 ** 2) return `${(value / 1024 ** 2).toFixed(0)} MB`;
  return `${Math.round(value / 1024)} KB`;
}

function formatRate(value: number): string {
  return `${formatBytes(value)}/s`;
}
