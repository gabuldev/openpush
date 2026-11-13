/// Paths of the openpush server API (v1). Shared by the CLI (uploads), the
/// server (routing) and the plugin (downloads) so none of them hard-codes a
/// URL layout.
class ServerPaths {
  const ServerPaths._();

  static String release(String appId, String releaseId) =>
      '/v1/apps/$appId/releases/${Uri.encodeComponent(releaseId)}';

  /// The release record itself. A file inside the release directory, since
  /// patches and channels live under [release] too.
  static String releaseRecord(String appId, String releaseId) => '${release(appId, releaseId)}/release.json';

  static String artifact(String appId, String releaseId, int patchNumber, String abi) =>
      '${release(appId, releaseId)}/patches/$patchNumber/$abi/libapp.so.gz';

  static String manifest(String appId, String releaseId, String channel) =>
      '${release(appId, releaseId)}/channels/$channel/manifest';
}
