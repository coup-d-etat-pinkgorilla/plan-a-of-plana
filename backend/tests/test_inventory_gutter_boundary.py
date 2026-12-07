"""Generated geometry only; no game captures or answer quantities."""
import unittest
from PIL import Image, ImageDraw
from core.inventory_grid_geometry import fit_equipment_grid, GridGeometryError
from test_inventory_equipment_geometry_esr1 import navigation


class GutterBoundaryTests(unittest.TestCase):
    def test_projected_edge_must_be_inside_viewport_for_both_profiles(self):
        nav = navigation()
        for source in ('equipment', 'item'):
            bottom = round(nav.regions['list_viewport'][source]['y2'] * 720)
            for edge_delta in (-1, 0, 1, 2):
                with self.subTest(source=source, edge_delta=edge_delta), Image.new('RGB', (1280, 720), 'black') as frame:
                    # A three-row band whose projected tile edge approaches the boundary.
                    end = bottom + edge_delta - 3
                    ImageDraw.Draw(frame).rectangle((0, end-2, 1279, end), fill=(204, 204, 204))
                    self.assertEqual(nav.gutter_tops(frame, source), [bottom-1] if edge_delta == -1 else [])

    def test_false_bottom_band_no_longer_breaks_real_grid(self):
        nav = navigation()
        base = nav.detail_recognizer.regions['sources']['equipment']['grid_slots']
        actual = [256, 354, 452, 551, 649]
        with Image.new('RGB', (1280, 720), 'black') as frame:
            draw = ImageDraw.Draw(frame)
            for edge in actual + [691]:
                draw.rectangle((0, edge-5, 1279, edge-3), fill=(204, 204, 204))
            edges = nav.gutter_tops(frame, 'equipment')
            self.assertEqual(edges, actual)
            self.assertIsNotNone(fit_equipment_grid(base, edges, 720))
        # An inconsistent interior band still fails; tolerance is unchanged.
        with self.assertRaises(GridGeometryError):
            fit_equipment_grid(base, [256, 354, 452, 551, 635], 720)


if __name__ == '__main__':
    unittest.main()
