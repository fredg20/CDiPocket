import unittest
from binascii import crc_hqx
from pathlib import Path
from struct import unpack_from
from tempfile import TemporaryDirectory

from tools.cue_to_cdip import HEADER, SCRAMBLE_MASK, SECTOR, pack_image


class ImageTest(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.cue = self.root / 'test.cue'
        self.image = self.root / 'test.cdip'

    def check_sector(self, image, number, payload, expected_q):
        start = HEADER + number * (SECTOR + 24)
        self.assertEqual(image[start:start + SECTOR], payload)
        q_words = image[start + SECTOR:start + SECTOR + 24]
        self.assertEqual(q_words[::2], bytes(12))
        self.assertEqual(q_words[1:20:2], bytes.fromhex(expected_q))
        self.assertEqual(crc_hqx(q_words[1::2], 0), 0x1D0F)

    def test_mixed_mode_preserves_sectors_and_indexes(self):
        data, gap, audio = bytes([0x5A]) * SECTOR, bytes(SECTOR), bytes([0xA3]) * SECTOR
        (self.root / 'first.bin').write_bytes(data * 2)
        (self.root / 'second track.bin').write_bytes(gap + audio * 2)
        self.cue.write_text('FILE "first.bin" BINARY\nTRACK 01 CDI/2352\nINDEX 01 00:00:00\n'
                            'FILE "second track.bin" BINARY\nTRACK 02 AUDIO\nINDEX 00 00:00:00\nINDEX 01 00:00:01\n')
        self.assertEqual(pack_image(self.cue, self.image), (2, 5))
        image = self.image.read_bytes()
        self.assertEqual(len(image) % SECTOR, 1024)
        self.assertEqual(unpack_from('>4sIII', image), (b'CDI1', 5, 15, 0))
        self.assertEqual(image[16:26], bytes.fromhex('41000100000000000200'))
        self.assertEqual(image[52:62], bytes.fromhex('01000200000300000203'))
        self.assertEqual(image[184:194], bytes.fromhex('0100A200001400000205'))
        self.check_sector(image, 1, data, '41010100000100000201')
        self.check_sector(image, 2, gap, '01020000000100000202')
        self.check_sector(image, 3, audio, '01020100000000000203')

    def test_audio_only_with_synthetic_pregap(self):
        audio = bytes([0x31, 0xF2]) * (SECTOR // 2)
        (self.root / 'album.bin').write_bytes(audio * 3)
        self.cue.write_text('FILE "album.bin" BINARY\nTRACK 01 AUDIO\nINDEX 01 00:00:00\n'
                            'TRACK 02 AUDIO\nPREGAP 00:00:02\nINDEX 01 00:00:02\n')
        self.assertEqual(pack_image(self.cue, self.image), (2, 5))
        image = self.image.read_bytes()
        self.assertEqual(unpack_from('>4sIII', image), (b'CDI1', 5, 15, 1))
        self.check_sector(image, 2, bytes(SECTOR), '01020000000200000202')
        self.check_sector(image, 4, audio, '01020100000000000204')

    def test_cdi_ready_preserves_pregap_and_audio_indexes(self):
        def mode2(payload, time):
            header = bytes.fromhex('00 ffffffffffffffffffff 00') + bytes.fromhex(time + '02')
            return (header + bytes(8) + payload).ljust(SECTOR, b'\0')

        def scramble(sector):
            return sector[:12] + bytes(a ^ b for a, b in zip(sector[12:], SCRAMBLE_MASK))

        descriptor = mode2(b'\x01CD-I \x01\x00CD-RTOS ', '000216')
        program = mode2(b'CD-i program', '000217')
        audio = bytes([0x31, 0xF2]) * (SECTOR // 2)
        first = bytes(SECTOR * 16) + scramble(descriptor) + program + audio
        second = bytes(SECTOR) + audio
        (self.root / 'first.bin').write_bytes(first)
        (self.root / 'second.bin').write_bytes(second)
        tracks = 'TRACK 01 AUDIO\nINDEX 00 00:00:00\nINDEX 01 00:00:18\n'
        self.cue.write_text('FILE "first.bin" BINARY\n' + tracks + 'FILE "second.bin" BINARY\n'
                            'TRACK 02 AUDIO\nINDEX 00 00:00:00\nINDEX 01 00:00:01\n')
        self.assertEqual(pack_image(self.cue, self.image), (2, 21))
        image = self.image.read_bytes()
        self.assertEqual(unpack_from('>4sIII', image), (b'CDI1', 21, 15, 0))
        self.assertEqual(image[16:26], bytes.fromhex('01000100000000000218'))
        self.assertEqual(image[88:98], bytes.fromhex('0100A000000600010000'))
        self.assertEqual(scramble(descriptor)[12:16], bytes.fromhex('01821662'))
        self.check_sector(image, 16, descriptor, '01010000000200000216')
        self.check_sector(image, 17, program, '01010000000100000217')
        self.check_sector(image, 18, audio, '01010100000000000218')
        self.check_sector(image, 19, bytes(SECTOR), '01020000000100000219')
        self.check_sector(image, 20, audio, '01020100000000000220')

        (self.root / 'merged.bin').write_bytes(first + second)
        self.cue.write_text('FILE "merged.bin" BINARY\n' + tracks +
                            'TRACK 02 AUDIO\nINDEX 00 00:00:19\nINDEX 01 00:00:20\n')
        merged_image = self.root / 'merged.cdip'
        self.assertEqual(pack_image(self.cue, merged_image), (2, 21))
        self.assertEqual(merged_image.read_bytes(), image)

    def test_hidden_audio_keeps_its_pregap_and_audio_flag(self):
        audio = bytes([0x56]) * SECTOR
        (self.root / 'album.bin').write_bytes(audio * 20)
        self.cue.write_text('FILE "album.bin" BINARY\nTRACK 01 AUDIO\n'
                            'INDEX 00 00:00:00\nINDEX 01 00:00:19\n')
        self.assertEqual(pack_image(self.cue, self.image), (1, 20))
        image = self.image.read_bytes()
        self.assertEqual(unpack_from('>4sIII', image), (b'CDI1', 20, 12, 1))
        self.check_sector(image, 16, audio, '01010000000300000216')

    def test_rejects_unsupported_or_partial_source_and_keeps_existing_output(self):
        (self.root / 'short.bin').write_bytes(bytes(SECTOR - 1))
        self.cue.write_text('FILE "short.bin" BINARY\nTRACK 01 AUDIO\nINDEX 01 00:00:00\n')
        with self.assertRaises(ValueError):
            pack_image(self.cue, self.image)
        self.assertFalse(self.image.exists())
        (self.root / 'short.bin').write_bytes(bytes(SECTOR))
        self.image.write_bytes(b'existing image')
        with self.assertRaises(FileExistsError):
            pack_image(self.cue, self.image)
        self.assertEqual(self.image.read_bytes(), b'existing image')


if __name__ == '__main__':
    unittest.main()
