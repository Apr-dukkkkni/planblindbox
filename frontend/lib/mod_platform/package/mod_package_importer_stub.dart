import 'mod_package_models.dart';
import 'mod_package_validator.dart';

bool get supportsV1ZipInstall => false;

Future<ModPackageImportSession> prepareV1PackageImport({
  required List<int> bytes,
  required int ownerId,
  required ModPackageValidator validator,
}) => Future<ModPackageImportSession>.error(
  UnsupportedError('当前平台暂不支持安装 ZIP 内容包'),
);

Future<ModPackageFileTransaction> prepareV1PackageUninstall({
  required int ownerId,
  required String modId,
  required String packageDirectory,
}) => Future<ModPackageFileTransaction>.error(
  UnsupportedError('当前平台暂不支持卸载 ZIP 内容包'),
);

Future<void> recoverV1PackageFileTransaction({
  required int ownerId,
  required Map<String, dynamic> transaction,
}) async {
  throw UnsupportedError('当前平台暂不支持恢复 ZIP 内容包文件事务');
}

Future<void> deleteV1PackageDirectory({
  required int ownerId,
  required String modId,
  required String packageDirectory,
}) async {}

Future<ModValidatedPackage> loadV1PackageContents({
  required int ownerId,
  required Map<String, dynamic> installation,
  required ModPackageValidator validator,
}) => Future<ModValidatedPackage>.error(UnsupportedError('当前平台暂不支持读取 ZIP 内容包'));
