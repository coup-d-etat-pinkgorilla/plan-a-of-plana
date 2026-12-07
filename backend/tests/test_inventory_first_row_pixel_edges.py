import unittest
from core.inventory_grid_geometry import GridGeometryError, fit_equipment_grid
from test_inventory_equipment_geometry_esr1 import navigation, regions

class EquipmentPixelEdgeTests(unittest.TestCase):
    def test_both_measured_phases_reproduce_every_integer_edge_and_keep_click_centres(self):
        base = regions()["sources"]["equipment"]["grid_slots"]
        for tops in ([254,352,450,548,647], [255,353,451,549,647]):
            with self.subTest(tops=tops):
                fit = fit_equipment_grid(base,tops,718,pixel_edges=True)
                self.assertTrue(fit.exact_pixel_fit)
                self.assertEqual(tops,[round((fit.origin + row*fit.pitch)*718) for row in range(1,6)])
                nav = navigation()
                nav._scan_slots = {"equipment":list(fit.slots)}
                nav._grid_heights = {"equipment":718}
                nav._inset_equipment_top = True
                page = nav.page_slots("equipment",0)
                for i in range(5):
                    for key in ("cx","cy","x1","x2","y2"):
                        self.assertEqual(fit.slots[i][key],page[i][key])
                    self.assertLessEqual(round((page[i]["y1"]-fit.slots[i]["y1"])*718),2)
                    self.assertTrue(nav._inside_viewport(page[i],"equipment",nav.regions["list_viewport"]["edge_margin"]))
                self.assertNotIn(0, nav.page_slots("equipment",.003))
                nav._inset_equipment_top = False
                self.assertNotIn(0, nav.page_slots("equipment",0))

    def test_clipped_or_irregular_rows_do_not_get_a_fit(self):
        base = regions()["sources"]["equipment"]["grid_slots"]
        for tops in ([253,351,449,547,646], [352,450,548,647], [254,352,450,548,850]):
            with self.subTest(tops=tops), self.assertRaises(GridGeometryError):
                fit_equipment_grid(base,tops,718,pixel_edges=True)

    def test_near_boundary_with_legacy_pitch_does_not_bypass_two_frame_calibration(self):
        base = regions()["sources"]["equipment"]["grid_slots"]
        with self.assertRaises(GridGeometryError):
            fit_equipment_grid(base,[257,357,458,559,660],718,pixel_edges=True)
