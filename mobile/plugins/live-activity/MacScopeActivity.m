#import <React/RCTBridgeModule.h>

@interface RCT_EXTERN_MODULE(MacScopeActivity, NSObject)
RCT_EXTERN_METHOD(sync:(NSDictionary *)session
                  resolve:(RCTPromiseResolveBlock)resolve
                  reject:(RCTPromiseRejectBlock)reject)
@end
