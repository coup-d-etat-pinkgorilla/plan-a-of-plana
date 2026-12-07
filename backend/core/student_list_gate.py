"""R-74: before a full student scan's first input, read whether the student list can hide an owned student.

The list applies its tab, the general/skill filter (shown by `FilterMarker_On`/`_Off`), the name search and
the yellow-dot-only toggle; the marker covers neither of the last two. A student's basic info then cycles,
with its arrows, only through the owned students of that list (Lead R-76 (3) and its 11-30 answers,
`debug/cm_r_g2_20261129/lead/scanner-rules.md`).

XB measured the KR client at 1280x720 on 11-30 (`debug/xb_g15_live_20261130/r74-colours.json`, `roster.md`):
the box means below for the three tabs, the filter marker and the search button. The KR client has no
yellow-dot-only toggle (XB 12-01 08:48: six TopMenu children, no FilterYeDotBtn in its prefab). Where the JP
prefab puts the toggle, the KR list shows plain top-bar paper; only that positive sight reads its state as off
(CM 12-01 11:00), and anything else keeps it unknown. Code reads; it never presses anything here.
"""
from __future__ import annotations

from dataclasses import dataclass

from PIL import ImageStat

# Boxes in 1280x720 client pixels (x1, y1, x2, y2), XB 11-30; scaled for other 16:9 sizes.
BOXES = {'all': (388, 100, 408, 127), 'striker': (529, 101, 542, 128), 'special': (669, 100, 685, 127),
         'filter_marker': (879, 95, 907, 119), 'search': (812, 97, 859, 127)}
TAB_SELECTED = {'all': (21, 55, 86), 'striker': (199, 28, 20), 'special': (6, 100, 235)}
TAB_UNSELECTED = (231, 242, 246)
FILTER_MARKER = {'off': (197, 198, 201), 'on': (40, 146, 253)}
SEARCH = {'closed': (219, 224, 232), 'open': (59, 153, 247)}  # an open box looks the same empty or not
# Largest per-channel distance of a box mean from a measured colour. The two states of every box differ
# by more than 150 in some channel.
TOLERANCE = 24
# The JP prefab's FilterYeDotBtn sits left of the tabs (x -692 units, the All tab -443; 150 x 114 units): about
# x 259-323, y 88-137 at 1280x720 by the tabs' 0.43 px per unit (debug/mmc_g17_20261201/runs/jp-topmenu.json).
# The tracked KR live list frame shows plain paper over this wider box (mean 142/190/213, channel spread <= 8,
# one faint 11 x 13 mark, no pixel channel more than 10 from the mean). A toggle there breaks the limits below.
DOT_SLOT = (230, 88, 350, 138)
DOT_SLOT_PAPER = (142, 190, 213)
DOT_SLOT_SPREAD = 12     # largest per-channel standard deviation in the box
DOT_SLOT_DEVIATION = 24  # largest distance of any pixel channel from the box mean


@dataclass(frozen=True)
class ListGateReading:
    tab: str  # all | striker | special | unknown
    filter_marker: str  # off | on | unknown
    search: str  # closed | open | unknown
    dot_only: str = 'unknown'  # off (KR paper where the JP toggle sits) | unknown; 'on' is never read

    @property
    def unread(self) -> bool:
        """The tab or the filter marker could not be read: the scan is refused (CM 19:25 decision 2)."""
        return self.tab == 'unknown' or self.filter_marker == 'unknown'

    @property
    def filtered(self) -> bool:
        """A tab other than All or a general/skill filter can hide owned students: the scan is refused."""
        return self.tab in ('striker', 'special') or self.filter_marker == 'on'

    @property
    def shows_every_owned(self) -> bool:
        """Every reducer read as off.

        The search counts as off only with its button closed: the toggle clears the input when it opens
        and when it closes (Lead 11-30 21:21), while an open box may hold a term (XB 19:03). An open or
        unread search, or a yellow-dot-only state not read as off, lets the scan run without this proof.
        """
        return (self.tab == 'all' and self.filter_marker == 'off' and self.search == 'closed'
                and self.dot_only == 'off')

    def describe(self) -> str:
        return (f'tab={self.tab} filter_marker={self.filter_marker} search={self.search} '
                f'dot_only={self.dot_only}')


def _near(value, colour) -> bool:
    return max(abs(a - b) for a, b in zip(value, colour)) <= TOLERANCE


def read_list_gate(frame) -> ListGateReading:
    """Read the student list frame (any 16:9 size); anything unexpected reads as unknown."""
    width, height = frame.size
    if width < 640 or abs(width * 9 - height * 16) > width * 9 // 100:
        return ListGateReading('unknown', 'unknown', 'unknown')
    sx, sy = width / 1280, height / 720
    rgb = frame if frame.mode == 'RGB' else frame.convert('RGB')
    try:
        def mean(name):
            x1, y1, x2, y2 = BOXES[name]
            with rgb.crop((round(x1 * sx), round(y1 * sy), round(x2 * sx), round(y2 * sy))) as crop:
                return ImageStat.Stat(crop).mean[:3]

        def state(value, colours):
            found = [name for name, colour in colours.items() if _near(value, colour)]
            return found[0] if len(found) == 1 else 'unknown'

        def paper():
            x1, y1, x2, y2 = DOT_SLOT
            with rgb.crop((round(x1 * sx), round(y1 * sy), round(x2 * sx), round(y2 * sy))) as crop:
                stat, extrema = ImageStat.Stat(crop), crop.getextrema()
            centre = stat.mean[:3]
            return (_near(centre, DOT_SLOT_PAPER) and max(stat.stddev[:3]) <= DOT_SLOT_SPREAD
                    and all(max(centre[i] - low, high - centre[i]) <= DOT_SLOT_DEVIATION
                            for i, (low, high) in enumerate(extrema[:3])))

        tabs = {name: mean(name) for name in TAB_SELECTED}
        selected = [name for name, value in tabs.items() if _near(value, TAB_SELECTED[name])]
        plain = [name for name, value in tabs.items() if _near(value, TAB_UNSELECTED)]
        tab = selected[0] if len(selected) == 1 and len(plain) == 2 else 'unknown'
        return ListGateReading(tab, state(mean('filter_marker'), FILTER_MARKER), state(mean('search'), SEARCH),
                               'off' if paper() else 'unknown')
    finally:
        if rgb is not frame:
            rgb.close()
