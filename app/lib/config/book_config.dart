/// Compile-time switches for the standalone book validation build.
///
/// Merge day: set [kUseBookService] to false and inject BookMainTransport
/// (ApiClient.instance) instead of BookHttpTransport. No other call site changes.
const bool kUseBookService = true;

const String kBookGuardMessage = '查书服务未配置，请到「我的 → 扫码设置」填写查书服务地址';
const String kBookUnavailableMessage = '查书服务未连接，可手动填写';
