import * as SecureStore from "expo-secure-store";
import type { NotificationPreferences, StoredEnvironment } from "./types";

const ENVIRONMENTS_KEY = "macscope.remote.environments.v1";
const ACTIVE_KEY = "macscope.remote.active-environment.v1";
const notificationKey = (environmentID: string) => `macscope.remote.notifications.v1.${environmentID}`;
const activityKey = (id: string) => `macscope.remote.activity.v1.${id}`;
const pinnedActionsKey = (environmentID: string) => `macscope.remote.pinned-actions.v1.${environmentID}`;

export const DEFAULT_PINNED_ACTIONS = [
  "power.keep-awake-start",
  "power.keep-awake-stop",
  "sound.toggle-system-mute",
  "windows.arrange",
];

// Serialize read-modify-write cycles, including refreshes finishing during a switch.
let writing = Promise.resolve();
function write(change: () => Promise<void>) {
  const operation = writing.then(change);
  writing = operation.catch(() => {});
  return operation;
}

export const remoteStorage = {
  rotateTokens(environment: StoredEnvironment, tokens: Pick<StoredEnvironment, "accessToken" | "accessExpiresAt" | "refreshToken" | "refreshExpiresAt">) {
    return write(async () => {
      const values = await this.environments();
      const saved = values.find(item => item.environmentID === environment.environmentID && item.deviceID === environment.deviceID);
      if (!saved) return;
      Object.assign(saved, tokens);
      await SecureStore.setItemAsync(ENVIRONMENTS_KEY, JSON.stringify(values), {
        keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
      });
      Object.assign(environment, tokens);
    });
  },

  async environments(): Promise<StoredEnvironment[]> {
    const raw = await SecureStore.getItemAsync(ENVIRONMENTS_KEY);
    if (!raw) return [];
    try {
      const parsed: unknown = JSON.parse(raw);
      return Array.isArray(parsed) ? (parsed as StoredEnvironment[]) : [];
    } catch {
      return [];
    }
  },

  async saveEnvironment(environment: StoredEnvironment): Promise<void> {
    return write(async () => {
      const values = await this.environments();
      const next = [...values.filter((value) => value.environmentID !== environment.environmentID), environment];
      await SecureStore.setItemAsync(ENVIRONMENTS_KEY, JSON.stringify(next), {
        keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
      });
      await SecureStore.setItemAsync(ACTIVE_KEY, environment.environmentID);
    });
  },

  async removeEnvironment(environmentID: string): Promise<void> {
    return write(async () => {
      const values = (await this.environments()).filter((value) => value.environmentID !== environmentID);
      await SecureStore.setItemAsync(ENVIRONMENTS_KEY, JSON.stringify(values), {
        keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
      });
      if ((await this.activeEnvironmentID()) === environmentID) {
        if (values[0]) await SecureStore.setItemAsync(ACTIVE_KEY, values[0].environmentID);
        else await SecureStore.deleteItemAsync(ACTIVE_KEY);
      }
      await SecureStore.deleteItemAsync(notificationKey(environmentID));
      await SecureStore.deleteItemAsync(activityKey(environmentID));
      await SecureStore.deleteItemAsync(pinnedActionsKey(environmentID));
    });
  },

  activeEnvironmentID: () => SecureStore.getItemAsync(ACTIVE_KEY),
  setActiveEnvironmentID: (environmentID: string) => SecureStore.setItemAsync(ACTIVE_KEY, environmentID),
  liveActivity: async (id: string) => (await SecureStore.getItemAsync(activityKey(id))) === "on",
  setLiveActivity: (id: string, value: boolean) =>
    SecureStore.setItemAsync(activityKey(id), value ? "on" : "off", {
      keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
    }),
  async notificationPreferences(environmentID: string): Promise<NotificationPreferences> {
    const raw = await SecureStore.getItemAsync(notificationKey(environmentID));
    if (!raw) return { alerts: false, presence: false, commands: false };
    try {
      return JSON.parse(raw) as NotificationPreferences;
    } catch {
      return { alerts: false, presence: false, commands: false };
    }
  },
  setNotificationPreferences: (environmentID: string, value: NotificationPreferences) =>
    SecureStore.setItemAsync(notificationKey(environmentID), JSON.stringify(value), {
      keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
    }),
  async pinnedActions(environmentID: string): Promise<string[]> {
    const raw = await SecureStore.getItemAsync(pinnedActionsKey(environmentID));
    if (!raw) return DEFAULT_PINNED_ACTIONS;
    try {
      const parsed: unknown = JSON.parse(raw);
      return Array.isArray(parsed) ? parsed.filter((item): item is string => typeof item === "string") : DEFAULT_PINNED_ACTIONS;
    } catch {
      return DEFAULT_PINNED_ACTIONS;
    }
  },
  setPinnedActions: (environmentID: string, actionIDs: string[]) =>
    SecureStore.setItemAsync(pinnedActionsKey(environmentID), JSON.stringify(actionIDs.slice(0, 6)), {
      keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY,
    }),
};
