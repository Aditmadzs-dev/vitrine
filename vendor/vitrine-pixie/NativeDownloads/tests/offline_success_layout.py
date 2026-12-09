"""Exercise inline and outlined callback layouts without a Spotify binary."""
import struct
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from target_patterns import offline_success_layout


class CallbackLayoutTest(unittest.TestCase):
    def fixture(self, outlined):
        data = bytearray(0x400)
        success, target, helper = 0x40, 0x100, 0x200
        data[success:success + 52] = bytes.fromhex(
            'ff4301d1f44f03a9fd7b04a9fd030191'
            '130040f92000c03de003803d20c0c03ce0c3803c688640f8000540f9ff2300b9e1030091')
        struct.pack_into('<I', data, success + 0x34, 0x94000000 | ((target - success - 0x34) // 4))
        entry = 'f44fbea9fd7b01a9fd430091' + ('e30301aa' if outlined else 'e20301aa') + 'f30300aa282040b91f090071'
        data[target:target + 28] = bytes.fromhex(entry)
        if outlined:
            data[target + 0x24:target + 0x38] = bytes.fromhex('600e40f900000094290940f90211009120013fd6')
            struct.pack_into('<I', data, target + 0x28, 0x94000000 | ((helper - target - 0x28) // 4))
            data[helper:helper + 16] = bytes.fromhex('611640f9689240f9090040f9c0035fd6')
        else:
            data[target + 0x24:target + 0x3c] = bytes.fromhex('600e40f9689240f9090040f9290940f90111009120013fd6')
        return data, success, target, helper

    def resolve(self, data, success):
        with patch('target_patterns.layout', return_value=(None, None, [(b'__TEXT', 0, 0, 0, len(data), 5)], None)):
            return offline_success_layout(data, success)

    def test_inline_and_outlined(self):
        for outlined in (False, True):
            data, success, _, helper = self.fixture(outlined)
            result = self.resolve(data, success)
            self.assertEqual(result['owner_descriptor'], '0x120')
            self.assertEqual('helper_guard' in result, outlined)
            if outlined:
                self.assertEqual(result['helper_guard']['offset'], hex(helper))
                self.assertEqual(bytes.fromhex(result['helper_guard']['bytes']), data[helper:helper + 16])

    def test_outline_changes_fail_closed(self):
        for where in ('call', 'helper', 'callsite'):
            data, success, target, helper = self.fixture(True)
            if where == 'call':
                struct.pack_into('<I', data, target + 0x28, 0x940003ff)
            elif where == 'helper':
                data[helper] ^= 1
            else:
                data[target + 0x30] ^= 1
            with self.assertRaises(ValueError):
                self.resolve(data, success)


if __name__ == '__main__':
    unittest.main()
