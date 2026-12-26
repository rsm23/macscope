const { withFinalizedMod, withInfoPlist } = require("expo/config-plugins");
const { execFileSync } = require("node:child_process");
const path = require("node:path");

module.exports = function withIOSLiveActivity(config) {
  config = withInfoPlist(config, mod => {
    mod.modResults.NSSupportsLiveActivities = true;
    return mod;
  });
  // Apply after Expo writes the host project, before CocoaPods integrates it.
  return withFinalizedMod(config, ["ios", mod => {
    const extension = mod.extra.eas.build.experimental.ios.appExtensions[0];
    execFileSync("ruby", [
      path.join(__dirname, "live-activity/install.rb"),
      extension.targetName, extension.bundleIdentifier, mod.ios.appleTeamId,
      mod.version, mod.ios.buildNumber,
    ], { cwd: mod.modRequest.platformProjectRoot, stdio: "inherit" });
    return mod;
  }]);
};
