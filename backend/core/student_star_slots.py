"""Native star-tab strips. Each file holds one grade at three capture sizes."""
import numpy as np
from PIL import Image

from core import recognition_thresholds as rt

RECIPE = "student-star-slots-v1"
DIRECTORY = "templates/generated/student_stars/"
SIZES = ((146, 31), (218, 46), (290, 60))
SHEET_WIDTH = max(width for width, _ in SIZES)
STRIP_HEIGHT = sum(height for _, height in SIZES)
GRADES = {(1 << grade) - 1: grade for grade in range(1, 6)}


def sheet_size(grade):
    return SHEET_WIDTH, STRIP_HEIGHT * (2 if grade == 1 else 1)


def tile_box(size, empty=False):
    start = STRIP_HEIGHT if empty else 0
    for width, height in SIZES:
        if size == (width, height):
            return 0, start, width, start + height
        start += height
    raise ValueError("Unknown star crop size")


def occupancy_images(grades):
    """Change only the pixels that change when each next star lights up."""
    images = np.asarray(grades, dtype=np.int16)
    changes = np.diff(images, axis=0)
    if (np.any(changes != 0, axis=3).sum(axis=0) > 1).any():
        raise ValueError("Star slot artwork overlaps")
    bank = np.repeat(images[:1], 32, axis=0)
    for slot, change in enumerate(changes):
        bank[(np.arange(32) & (1 << slot)) != 0] += change
    return bank.astype(np.uint8)


def normalized(rows):
    values = np.stack(rows).astype(np.float32)
    values -= values.mean(axis=1, keepdims=True)
    values /= np.maximum(np.linalg.norm(values, axis=1, keepdims=True), 1e-9)
    return values


def luminance(image):
    with image.convert("L") as gray:
        return np.array(gray).ravel()


def yellow(pixels):
    return pixels[:, :, 0].astype(np.float32) - pixels[:, :, 2]


def score_rows(rows, reference):
    return np.einsum("ij,kj->ik", normalized(rows), reference, optimize=False)


class StarSlotBank:
    def __init__(self, sheets, size):
        grades = []
        for grade in range(6):
            source = sheets[str(max(1, grade))]
            if source.size != sheet_size(max(1, grade)):
                raise ValueError("Unexpected star grade sheet size")
            with source.crop(tile_box(size, empty=grade == 0)) as tile:
                grades.append(np.array(tile))
        pixels = occupancy_images(grades)
        gray = []
        for pattern in pixels:
            with Image.fromarray(pattern) as image:
                gray.append(luminance(image))
        self.gray = normalized(gray)
        self.chroma = normalized([yellow(pattern).ravel() for pattern in pixels])
        self.empty = pixels[0].astype(np.float32)
        self.filled = pixels[31].astype(np.float32)
        self.weight = np.stack([
            np.square(pixels[1 << slot] - self.empty).sum(axis=2) for slot in range(5)
        ])

    def read(self, crop):
        gray = luminance(crop)
        if gray.mean() < 80 or gray.std() < 12:
            return None, 0.0, "low_signal"
        pixels, gray_rows = [], []
        for offset in ((0, 0), (-1, 0), (1, 0), (0, -1), (0, 1)):
            with Image.new("RGB", crop.size, "white") as aligned:
                aligned.paste(crop, offset)
                pixels.append(np.array(aligned))
                gray_rows.append(luminance(aligned))
        scores = score_rows(gray_rows, self.gray)
        ranks = scores.max(axis=0)
        second, best = np.argsort(ranks)[-2:]
        score = float(ranks[best])
        minimum = rt.value("student.star.tab.score")
        margin = rt.value("student.star.tab.margin")
        if best not in GRADES or score < minimum:
            return None, score, "invalid_pattern_or_low_score"
        aligned = pixels[scores[:, best].argmax()].astype(np.float32)
        distance = np.square(aligned - self.empty).sum(axis=2) - np.square(aligned - self.filled).sum(axis=2)
        votes = (distance * self.weight).sum(axis=(1, 2))
        for slot, vote in enumerate(votes):
            if vote == 0 or (vote > 0) != bool(best & (1 << slot)):
                return None, score, "slot_disagreement"
        if score - ranks[second] >= margin:
            return GRADES[best], score, "shape_and_slots"
        colors = score_rows([yellow(image).ravel() for image in pixels], self.chroma).max(axis=0)
        runner, winner = np.argsort(colors)[-2:]
        if winner == best and colors[best] >= minimum and colors[best] - colors[runner] >= margin:
            return GRADES[best], score, "color_and_slots"
        return None, score, "insufficient_margin"
