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

  if (envPath && !fs.existsSync(candidate)) {
    throw new Error("ANDROID_GOOGLE_SERVICES_FILE does not point to a readable Firebase configuration.");
  }
  if (fs.existsSync(candidate)) {
    const services = JSON.parse(fs.readFileSync(candidate, "utf8"));
    const client = services.client?.find(item =>
      item.client_info?.android_client_info?.package_name === config.android.package);
    if (!client?.client_info?.mobilesdk_app_id || !services.project_info?.project_number ||
        !client.api_key?.some(key => key.current_key)) {
      throw new Error("Expected google-services.json for MacScope Remote, never a service account key.");
    }
    config.android.googleServicesFile = candidate;
  }
  return config;
};
