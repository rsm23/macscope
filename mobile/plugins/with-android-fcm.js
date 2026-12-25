const fs = require("fs");
const path = require("path");

/**
 * Configures Firebase Cloud Messaging (google-services.json) automatically when
 * a local or EAS-injected google-services.json file is present, while keeping
 * open-source and CI builds functional when the credential file is absent.
 */
module.exports = function withAndroidFCM(config) {
  const envPath = process.env.ANDROID_GOOGLE_SERVICES_FILE;
  const candidate = envPath
    ? path.resolve(envPath)
    : path.join(config._internal?.projectRoot ?? process.cwd(), "google-services.json");

  if (fs.existsSync(candidate)) {
    config.android = config.android ?? {};
    config.android.googleServicesFile = candidate;
  }
  return config;
};
