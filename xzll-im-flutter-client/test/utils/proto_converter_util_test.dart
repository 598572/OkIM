import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xzll_im_flutter_client/utils/proto_converter_util.dart';

/// `ProtoConverterUtil` 单测：UUID / snowflake / content 的双向编解码 + 校验。
/// 纯函数，无 IO、无依赖。
void main() {
  const uuid = '550e8400-e29b-41d4-a716-446655440000';
  final expectedUuidBytes = [
    0x55, 0x0e, 0x84, 0x00, 0xe2, 0x9b, 0x41, 0xd4, //
    0xa7, 0x16, 0x44, 0x66, 0x55, 0x44, 0x00, 0x00,
  ];

  group('uuidStringToBytes', () {
    test('合法 uuid → 16 字节', () {
      expect(ProtoConverterUtil.uuidStringToBytes(uuid), expectedUuidBytes);
    });

    test('大写 hex 同样可解析（int.parse radix 16 大小写不敏感）', () {
      expect(
        ProtoConverterUtil.uuidStringToBytes(uuid.toUpperCase()),
        expectedUuidBytes,
      );
    });

    test('空串 → 空 Uint8List', () {
      expect(ProtoConverterUtil.uuidStringToBytes('').toList(), isEmpty);
    });

    test('去掉连字符后长度 != 32 → ArgumentError', () {
      expect(
        () => ProtoConverterUtil.uuidStringToBytes('550e8400-e29b-41d4-a716'),
        throwsArgumentError,
      );
    });

    test('非 hex 字符 → FormatException', () {
      expect(
        () => ProtoConverterUtil.uuidStringToBytes(
          'zzzzzzzz-zzzz-zzzz-zzzz-zzzzzzzzzzzz',
        ),
        throwsFormatException,
      );
    });
  });

  group('bytesToUuidString', () {
    test('16 字节 → 标准 uuid（小写）', () {
      expect(ProtoConverterUtil.bytesToUuidString(expectedUuidBytes), uuid);
    });

    test('空 → 空串', () {
      expect(ProtoConverterUtil.bytesToUuidString([]), '');
    });

    test('长度 15 → 空串', () {
      expect(ProtoConverterUtil.bytesToUuidString(List.filled(15, 0)), '');
    });

    test('长度 17 → 空串', () {
      expect(ProtoConverterUtil.bytesToUuidString(List.filled(17, 0)), '');
    });
  });

  test('UUID 双向 round trip', () {
    expect(
      ProtoConverterUtil.bytesToUuidString(
        ProtoConverterUtil.uuidStringToBytes(uuid),
      ),
      uuid,
    );
  });

  group('snowflakeStringToInt64 / int64ToSnowflakeString', () {
    test('合法雪花 ID → Int64', () {
      const s = '1988484031183061064';
      expect(ProtoConverterUtil.snowflakeStringToInt64(s), Int64.parseInt(s));
    });

    test('空串 → Int64.ZERO', () {
      expect(ProtoConverterUtil.snowflakeStringToInt64(''), Int64.ZERO);
    });

    test('非数字 → Int64.ZERO（捕获异常）', () {
      expect(ProtoConverterUtil.snowflakeStringToInt64('abc'), Int64.ZERO);
    });

    // Characterization（钉当前行为）：fixnum 的 Int64.parseInt 对超范围值
    // 不抛异常，而是按 2^64 静默回绕。因此本函数的 try/catch 只能兜住「非
    // 数字」输入，兜不住「数字溢出」——溢出会返回一个被回绕的错误值（而非
    // ZERO）。若后续改成显式校验范围，更新此断言。详见报告。
    test('超出 Int64 范围 → 静默回绕（不抛、不归零；BUG：钉当前行为）', () {
      // 99999999999999999999 mod 2^64 = 7766279631452241919
      expect(
        ProtoConverterUtil.snowflakeStringToInt64('99999999999999999999'),
        Int64.parseInt('7766279631452241919'),
      );
    });

    test('int64ToSnowflakeString 返回十进制串', () {
      expect(
        ProtoConverterUtil.int64ToSnowflakeString(Int64(123456)),
        '123456',
      );
    });

    test('双向 round trip', () {
      const s = '1988484031183061064';
      expect(
        ProtoConverterUtil.int64ToSnowflakeString(
          ProtoConverterUtil.snowflakeStringToInt64(s),
        ),
        s,
      );
    });
  });

  group('contentStringToBytes / bytesToContentString', () {
    test('空串 → 空 Uint8List', () {
      expect(ProtoConverterUtil.contentStringToBytes('').toList(), isEmpty);
    });

    test('bytesToContentString 空入参 → 空串', () {
      expect(ProtoConverterUtil.bytesToContentString([]), '');
    });

    test('ASCII "hi" → code units [104,105]', () {
      expect(ProtoConverterUtil.contentStringToBytes('hi').toList(), [
        104,
        105,
      ]);
    });

    test('ASCII round trip', () {
      const s = 'hello world 123';
      expect(
        ProtoConverterUtil.bytesToContentString(
          ProtoConverterUtil.contentStringToBytes(s),
        ),
        s,
      );
    });

    test('Latin-1 字符（U+00B1）可 round trip', () {
      expect(ProtoConverterUtil.contentStringToBytes('±').toList(), [0xB1]);
      expect(ProtoConverterUtil.bytesToContentString([0xB1]), '±');
    });

    // Characterization（钉当前行为）：文档注释自称 UTF-8，实现却用
    // `String.codeUnits`（UTF-16）并截断为 Uint8List，导致 >0xFF 的字符
    // （中文、'€' 等）发生有损转换。若后续按 UTF-8 修复 lib，以下断言需
    // 同步更新。详见报告。
    test('非 Latin-1 字符有损（BUG：钉当前实际行为）', () {
      // '€' = U+20AC = 8364，截断到 8 位 → 0xAC = 172
      expect(ProtoConverterUtil.contentStringToBytes('€').toList(), [0xAC]);
      // 反向 [0xAC] → U+00AC '¬'，而非 '€'
      expect(ProtoConverterUtil.bytesToContentString([0xAC]), '¬');
    });
  });

  group('intToInt64 / int64ToInt', () {
    test('intToInt64 包装为 Int64', () {
      expect(ProtoConverterUtil.intToInt64(42), Int64(42));
    });

    test('双向 round trip（VM 64-bit int 范围内）', () {
      const n = 1988484031183061064; // 典型雪花，VM int 可表示
      expect(
        ProtoConverterUtil.int64ToInt(ProtoConverterUtil.intToInt64(n)),
        n,
      );
    });
  });

  group('批量列表转换', () {
    test('snowflakeStringsToInt64List 逐项映射', () {
      expect(
        ProtoConverterUtil.snowflakeStringsToInt64List([
          '1',
          '2',
          '1988484031183061064',
        ]),
        [Int64(1), Int64(2), Int64.parseInt('1988484031183061064')],
      );
    });

    test('int64ListToSnowflakeStrings 逐项映射', () {
      expect(
        ProtoConverterUtil.int64ListToSnowflakeStrings([Int64(1), Int64(2)]),
        ['1', '2'],
      );
    });

    test('空列表 round trip', () {
      expect(ProtoConverterUtil.snowflakeStringsToInt64List([]), <Int64>[]);
      expect(ProtoConverterUtil.int64ListToSnowflakeStrings([]), <String>[]);
    });

    test('批量中非法项降级为 ZERO', () {
      expect(ProtoConverterUtil.snowflakeStringsToInt64List(['x', '5']), [
        Int64.ZERO,
        Int64(5),
      ]);
    });
  });

  group('isValidUuid', () {
    test('合法小写 → true', () {
      expect(ProtoConverterUtil.isValidUuid(uuid), isTrue);
    });

    test('合法大写 → true（大小写不敏感）', () {
      expect(ProtoConverterUtil.isValidUuid(uuid.toUpperCase()), isTrue);
    });

    test('空串 → false', () {
      expect(ProtoConverterUtil.isValidUuid(''), isFalse);
    });

    test('段长错误 → false', () {
      expect(
        ProtoConverterUtil.isValidUuid('550e8400-e29b-41d4-a716-44665544000'),
        isFalse,
      );
    });

    test('非 hex 字符 → false', () {
      expect(
        ProtoConverterUtil.isValidUuid('gggggggg-gggg-gggg-gggg-gggggggggggg'),
        isFalse,
      );
    });

    test('缺少连字符 → false', () {
      expect(
        ProtoConverterUtil.isValidUuid('550e8400e29b41d4a716446655440000'),
        isFalse,
      );
    });
  });

  group('isValidSnowflakeId', () {
    test('19 位数字 → true', () {
      expect(
        ProtoConverterUtil.isValidSnowflakeId('1988484031183061064'),
        isTrue,
      );
    });

    test('空串 → false', () {
      expect(ProtoConverterUtil.isValidSnowflakeId(''), isFalse);
    });

    test('14 位（过短）→ false', () {
      expect(ProtoConverterUtil.isValidSnowflakeId('12345678901234'), isFalse);
    });

    test('15 位（下界）→ true', () {
      expect(ProtoConverterUtil.isValidSnowflakeId('123456789012345'), isTrue);
    });

    test('20 位但超出 int64 → false（int.tryParse 返回 null）', () {
      // 注意：长度在 15-20 区间，但值超 VM int64，tryParse 仍判失败。
      expect(
        ProtoConverterUtil.isValidSnowflakeId('12345678901234567890'),
        isFalse,
      );
    });

    test('21 位（过长）→ false', () {
      expect(
        ProtoConverterUtil.isValidSnowflakeId('123456789012345678901'),
        isFalse,
      );
    });

    test('非数字 → false', () {
      expect(ProtoConverterUtil.isValidSnowflakeId('abc'), isFalse);
    });
  });
}
