const { withInfoPlist } = require("expo/config-plugins");

/**
 * Enables iOS Live Activities support in Info.plist so MacScope Remote can
 * display live Focus Timer and Keep Awake status on the Lock Screen and
 * Dynamic Island.
 */
module.exports = function withIOSLiveActivity(config) {
  return withInfoPlist(config, (mod) => {
    mod.modResults.NSSupportsLiveActivities = true;
    mod.modResults.NSSupportsLiveActivitiesFrequentUpdates = false;
    return mod;
  });
};
