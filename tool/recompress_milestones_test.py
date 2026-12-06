import tempfile
import unittest
from pathlib import Path
from PIL import Image

from tool.recompress_milestones import RecompressConfig, check_directory, recompress_image


class RecompressMilestonesTest(unittest.TestCase):
    def test_recompress_shrinks_wide_image_and_passes_check(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "sample.webp"
            img = Image.effect_noise((1600, 1000), 40).convert("RGB")
            img.save(p, format="WEBP", quality=95)
            before, after, b_size, a_size, changed = recompress_image(
                p, RecompressConfig(max_width=960, quality=72, target_bytes=90 * 1024)
            )
            self.assertTrue(changed)
            self.assertEqual(b_size, (1600, 1000))
            self.assertEqual(a_size, (960, 600))
            self.assertLess(after, before)
            self.assertEqual(check_directory(Path(tmp), max_width=960, target_bytes=200 * 1024), [])


if __name__ == "__main__":
    unittest.main()
