import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/file_download_util.dart';

/// SEC-14 文件下载路径净化单测（CWE-22/459）：
/// basename 化、路径穿越剔除、控制/非法字符替换、超长截断、空兜底、重名追加序号。
void main() {
  group('sec14 sanitizeFileName', () {
    test('路径穿越 ../../x 被 basename 化', () {
      expect(FileDownloadUtil.sanitizeFileName('../../x.pdf'), 'x.pdf');
    });

    test('反斜杠穿越 ..\\\\x 被处理', () {
      expect(FileDownloadUtil.sanitizeFileName('..\\\\x.png'), 'x.png');
    });

    test('纯 .. 段被剔除', () {
      final n = FileDownloadUtil.sanitizeFileName('..//..//secret.db');
      expect(n.contains('..'), isFalse);
      expect(n, 'secret.db');
    });

    test('空/纯非法输入兜底 file', () {
      expect(FileDownloadUtil.sanitizeFileName(''), 'file');
      expect(FileDownloadUtil.sanitizeFileName('../../'), 'file');
      expect(FileDownloadUtil.sanitizeFileName('..'), 'file');
    });

    test('控制字符与非法字符被替换', () {
      final n = FileDownloadUtil.sanitizeFileName('a\x00b\x1fc:d*e?f"g<h>i|j');
      expect(n, 'a_b_c_d_e_f_g_h_i_j');
    });

    test('超长文件名截断且保留扩展名', () {
      final long = '${'a' * 300}.pdf';
      final n = FileDownloadUtil.sanitizeFileName(long);
      expect(n.length, lessThanOrEqualTo(128));
      expect(n.endsWith('.pdf'), isTrue);
    });

    test('正常文件名原样保留', () {
      expect(FileDownloadUtil.sanitizeFileName('report-2026_v2.pdf'),
          'report-2026_v2.pdf');
    });
  });

  group('sec14 dedupeFileName', () {
    test('重名追加序号而非覆盖', () {
      expect(FileDownloadUtil.dedupeFileName('a.pdf', (n) => false), 'a.pdf');
      expect(FileDownloadUtil.dedupeFileName('a.pdf', (n) => n == 'a.pdf'),
          'a (1).pdf');
      expect(
          FileDownloadUtil.dedupeFileName(
              'a.pdf', (n) => n == 'a.pdf' || n == 'a (1).pdf'),
          'a (2).pdf');
    });
  });
}
