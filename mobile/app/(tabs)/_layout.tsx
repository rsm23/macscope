import { useSafeAreaInsets } from "react-native-safe-area-context";
import { Tabs } from "expo-router";
import React from "react";
import { Text, type ColorValue } from "react-native";
import { useTheme } from "@/ui/theme";

const icon = (symbol: string, color: ColorValue) => <Text style={{ color, fontSize: 18, fontWeight: "800" }}>{symbol}</Text>;

export default function TabLayout() {
  const insets = useSafeAreaInsets();
  const theme = useTheme();
  return (
    <Tabs screenOptions={{ headerShown: false, sceneStyle: { backgroundColor: theme.background, paddingLeft: insets.left, paddingRight: insets.right }, tabBarActiveTintColor: theme.accent, tabBarInactiveTintColor: theme.secondary, tabBarLabelStyle: { fontSize: 10, paddingHorizontal: 0, fontWeight: "800", marginTop: 1 }, tabBarItemStyle: { paddingTop: 5 }, tabBarStyle: { backgroundColor: "#0B1118", borderTopColor: theme.border, height: 60 + insets.bottom } }}>
      <Tabs.Screen name="index" options={{ title: "Overview", tabBarIcon: ({ color }) => icon("◉", color) }} />
      <Tabs.Screen name="live" options={{ title: "Live", tabBarIcon: ({ color }) => icon("⌁", color) }} />
      <Tabs.Screen name="utilities" options={{ title: "Tools", tabBarIcon: ({ color }) => icon("◇", color) }} />
      <Tabs.Screen name="library" options={{ title: "Library", tabBarIcon: ({ color }) => icon("▣", color) }} />
      <Tabs.Screen name="settings" options={{ title: "Settings", tabBarIcon: ({ color }) => icon("••", color) }} />
    </Tabs>
  );
}
