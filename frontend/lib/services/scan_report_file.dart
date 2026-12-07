// X5U: 스캔 신고 ZIP 저장(contracts/scan-report-v1 "use the native Save dialog … Canceling the dialog writes nothing").
// 업로드 · 메시지 · 폴더 열기 없음. 시험은 가짜 저장 위치를 넘긴다.
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

const _zipTypeGroup = XTypeGroup(
  label: 'Plan A of Plana scan report',
  extensions: <String>['zip'],
  mimeTypes: <String>['application/zip'],
);

abstract interface class ScanReportFileService {
  /// 저장 대화상자로 [bytes]를 쓴다. 저장한 경로, 취소면 null(아무것도 쓰지 않는다).
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  });
}

class NativeScanReportFileService implements ScanReportFileService {
  const NativeScanReportFileService();

  @override
  Future<String?> save({
    required String suggestedName,
    required Uint8List bytes,
  }) async {
    final location = await getSaveLocation(
      acceptedTypeGroups: const <XTypeGroup>[_zipTypeGroup],
      suggestedName: suggestedName,
    );
    if (location == null) return null;
    final file = XFile.fromData(
      bytes,
      mimeType: 'application/zip',
      name: suggestedName,
    );
    await file.saveTo(location.path);
    return location.path;
  }
}
