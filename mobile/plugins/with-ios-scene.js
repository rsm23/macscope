const { withAppDelegate, withInfoPlist } = require("expo/config-plugins");

// SDK 57's template creates the window before a scene exists. UIKit requires
// scene-based launch when linked against iOS 27, including single-window apps.
module.exports = function withIOSScene(config) {
  config = withInfoPlist(config, mod => {
    mod.modResults.UIApplicationSceneManifest = {
      UIApplicationSupportsMultipleScenes: false,
      UISceneConfigurations: {
        UIWindowSceneSessionRoleApplication: [{
          UISceneConfigurationName: "MacScope",
          UISceneDelegateClassName: "$(PRODUCT_MODULE_NAME).MacScopeSceneDelegate",
        }],
      },
    };
    return mod;
  });
  return withAppDelegate(config, mod => {
    const source = mod.modResults.contents;
    if (source.includes("class MacScopeSceneDelegate")) return mod;
    const launch = /    window = UIWindow\(frame: UIScreen.main.bounds\)[\s\S]*?launchOptions: launchOptions\)/;
    if (!launch.test(source)) throw new Error("Review Expo's new window bootstrap before building MacScope.");
    mod.modResults.contents = source
      .replace("  var window: UIWindow?", "  var window: UIWindow?\n  var initialOptions: [UIApplication.LaunchOptionsKey: Any]?")
      .replace(launch, "    initialOptions = launchOptions") + `
final class MacScopeSceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    guard let scene = scene as? UIWindowScene,
          let app = UIApplication.shared.delegate as? AppDelegate,
          let factory = app.reactNativeFactory else { return }
    let window = UIWindow(windowScene: scene)
    self.window = window
    app.window = window
    var launch = app.initialOptions ?? [:]
    if let url = options.urlContexts.first?.url { launch[.url] = url }
    factory.startReactNative(withModuleName: "main", in: window, launchOptions: launch)
    window.makeKeyAndVisible()
  }

  func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    guard let app = UIApplication.shared.delegate as? AppDelegate else { return }
    for context in contexts {
      _ = app.application(UIApplication.shared, open: context.url, options: [:])
    }
  }

  func scene(_ scene: UIScene, continue activity: NSUserActivity) {
    guard let app = UIApplication.shared.delegate as? AppDelegate else { return }
    _ = app.application(UIApplication.shared, continue: activity, restorationHandler: { _ in })
  }
}
`;
    return mod;
  });
};
