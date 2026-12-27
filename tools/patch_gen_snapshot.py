#!/usr/bin/env python3
"""Patch a stock Flutter Android gen_snapshot_armv7 for the Vita engine.

The flutter-vita engine (engine 059e1168) is built from a fork of the Dart SDK
(dde9ec8a) whose snapshot format differs from the stock Flutter 3.47.7 engine
only in two strings recorded in every AOT snapshot:

  * the snapshot version hash -- the MD5 of 17 Dart VM source files, changed
    only by a DART_TARGET_OS_VITA branch in runtime/vm/dart.cc;
  * the target-OS token in the feature string: " vita" instead of " android".

Without these the Vita engine rejects the app's snapshot at startup with
"Wrong full snapshot version, expected '7dec...' found '0451...'".

The patched compiler must also be invoked with `--sim-use-hardfp`. The stock
Android build defaults FFI C calls to softfp (doubles in core registers or on
the stack), while the Vita engine is built hardfp. Without that flag the first
dart:ui call with a double (ParagraphBuilder::Create) passes its arguments in
the wrong slots and crashes inside Dart_IsNull.

Usage:
    patch_gen_snapshot.py <stock-gen_snapshot> <output>
"""

import sys

OLD_HASH = b'0451907c2eaa8467e848c0067bfe8ed4'
NEW_HASH = b'7dec3574980b304ba1ebdfd5c5fecc36'  # flutter-vita dart-sdk dde9ec8a

OLD_OS_STRING = b' android'  # only occurrence in the binary, in Dart::FeaturesString
NEW_OS_STRING = b' vita\x00\x00\x00'  # same 8-byte slot, C-string " vita"

# Dart::FeaturesString inlines `buffer.AddString(" android")` after constant
# folding strlen(" android") == 8. The two immediate lengths (capacity check
# and copy size) must become 5 for " vita". These offsets are for the Linux
# x64 Flutter 3.47.7 android-arm-release gen_snapshot_armv7.
EXPECTED_LENGTH_SITES = (0x1D77DF, 0x1D77E4)
EXPECTED_LENGTH = 8
NEW_LENGTH = 5


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    src, dst = sys.argv[1], sys.argv[2]
    data = bytearray(open(src, 'rb').read())

    if data.count(OLD_HASH) != 1:
        print('hash string not found exactly once', file=sys.stderr)
        return 1
    i = data.find(OLD_HASH)
    data[i:i + len(OLD_HASH)] = NEW_HASH

    if data.count(OLD_OS_STRING) != 1:
        print('target-OS string not found exactly once', file=sys.stderr)
        return 1
    j = data.find(OLD_OS_STRING)
    if len(OLD_OS_STRING) != len(NEW_OS_STRING):
        print('target-OS slot size mismatch', file=sys.stderr)
        return 1
    data[j:j + len(OLD_OS_STRING)] = NEW_OS_STRING

    for off in EXPECTED_LENGTH_SITES:
        if data[off] != EXPECTED_LENGTH:
            print('unexpected byte at %#x: %#x' % (off, data[off]), file=sys.stderr)
            return 1
        data[off] = NEW_LENGTH

    with open(dst, 'wb') as f:
        f.write(data)
    print('patched %s -> %s' % (src, dst))
    return 0


if __name__ == '__main__':
    sys.exit(main())
