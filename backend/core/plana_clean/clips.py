"""NP0035 playback layers and descriptor construction."""
from dataclasses import dataclass
from .skeleton import FormatError


IDLE = "Idle_01"
EYES = "Eye_Close_01"
FRONT = "Set_Front"
FPS = 30
BLINK_START = 3.0


@dataclass(frozen=True)
class Clip:
    name: str
    variant: str
    duration: float
    source_duration: float
    eye_duration: float

    @property
    def id(self):
        return {"authored": "src:", "hold": "hold:", "hold_blink": "blink:"}[self.variant] + self.name

    @property
    def kind(self):
        if self.name == IDLE:
            return "idle"
        if self.name.startswith("Set_"):
            return "pose"
        if self.name == EYES:
            return "blink"
        return "expression" if self.name.isdecimal() else "control"

    def layers(self, t):
        pose = self.name if self.kind == "pose" else FRONT
        phase = 0. if t >= round(self.duration*FPS)/FPS else t
        layers = [(pose, 0.), (IDLE, phase)]
        if self.kind in ("idle", "pose"):
            return layers
        layers.append((self.name, min(self.source_duration,t) if self.variant == "authored" else self.source_duration))
        if self.variant == "hold_blink" and BLINK_START <= t <= BLINK_START + self.eye_duration:
            layers.append((EYES, t-BLINK_START))
        return layers

    def descriptor(self):
        repeat = self.variant != "authored" or self.kind in ("idle", "pose")
        overlay = self.kind not in ("idle", "pose")
        window = [BLINK_START, BLINK_START+self.eye_duration] if self.variant == "hold_blink" else None
        return dict(kind=self.kind, variant=self.variant, source_clip=self.name,
                    base="src:"+IDLE if overlay else None, fps=FPS, frame_count=round(self.duration*FPS)+1,
                    repeat=repeat, one_shot=not repeat, idle_overlay=overlay,
                    phase_policy="shared_idle" if repeat else "authored_preview",
                    default_enabled=self.variant != "hold_blink", blink_window=window, duration=self.duration,
                    play_duration=self.duration if repeat else self.source_duration, source_duration=self.source_duration)


def clip_list(skeleton, selection):
    if selection not in ("tutorial", "full"):
        raise FormatError("unknown clip selection")
    durations = {name:max(track.times[-1] for track in tracks) for name, tracks in skeleton.animations.items()}
    expressions = [name for name in durations if name.isdecimal()]
    specs = [(IDLE, "authored")]
    if selection == "full":
        specs.extend((name, "authored") for name in durations if name != IDLE)
        specs.extend((name, "hold") for name in expressions)
    specs.extend((name, "hold_blink") for name in expressions)
    return [Clip(name, variant, durations[IDLE], durations[name], durations[EYES]) for name, variant in specs]
