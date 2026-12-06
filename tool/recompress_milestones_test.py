import io
from contextlib import redirect_stderr
import tempfile
import unittest
from pathlib import Path
from PIL import Image, ImageDraw

from tool.recompress_milestones import (
    BudgetExceededError,
    RecompressConfig,
    check_directory,
    main,
    recompress_image,
)


def _sample_photo(width: int = 1600, height: int = 1000) -> Image.Image:
    base = Image.linear_gradient("L").resize((width, height)).convert("RGB")
    grain = Image.effect_noise((width, height), 14).convert("RGB")
    photo = Image.blend(base, grain, 0.35)
    draw = ImageDraw.Draw(photo)
    for step in range(0, width, 40):
        draw.rectangle([step, (step * 7) % height, step + 28, ((step * 7) % height) + 60], outline=(220, 180, 90))
    return photo


class RecompressMilestonesTest(unittest.TestCase):
    def test_recompress_shrinks_wide_image_and_passes_check(self) -> None:
        cfg = RecompressConfig(max_width=960, quality=72, target_bytes=90 * 1024)
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "sample.webp"
            _sample_photo(1600, 1000).save(p, format="WEBP", quality=98)
            before, after, b_size, a_size, changed = recompress_image(p, cfg)
            self.assertTrue(changed)
            self.assertEqual(b_size, (1600, 1000))
            self.assertEqual(a_size, (960, 600))
            self.assertLess(after, before)
            self.assertLessEqual(after, cfg.target_bytes)
            self.assertEqual(
                check_directory(Path(tmp), max_width=cfg.max_width, target_bytes=cfg.target_bytes),
                [],
            )

    def test_budget_exhaustion_preserves_source_and_fails_cli(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp) / "noisy.webp"
            Image.effect_noise((1200, 800), 40).convert("RGB").save(p, format="WEBP", quality=90)
            original = p.read_bytes()
            with self.assertRaises(BudgetExceededError):
                recompress_image(p, RecompressConfig(max_width=960, quality=72, target_bytes=1024))
            self.assertEqual(p.read_bytes(), original)

            err = io.StringIO()
            with redirect_stderr(err):
                code = main(["--dir", tmp, "--target-bytes", "1024"])
            self.assertEqual(code, 1)
            self.assertIn("FAIL:", err.getvalue())
            self.assertEqual(p.read_bytes(), original)

    def test_missing_directory_rejected_while_empty_directory_allowed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            missing = Path(tmp) / "missing"
            err = io.StringIO()
            with redirect_stderr(err):
                self.assertEqual(main(["--check", "--dir", str(missing)]), 1)
                self.assertEqual(main(["--dir", str(missing)]), 1)
            with self.assertRaises(NotADirectoryError):
                check_directory(missing)

            empty = Path(tmp) / "empty"
            empty.mkdir()
            self.assertEqual(main(["--check", "--dir", str(empty)]), 0)
            self.assertEqual(main(["--dir", str(empty)]), 0)


if __name__ == "__main__":
    unittest.main()
