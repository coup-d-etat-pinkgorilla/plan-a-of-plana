"""Read-only runtime paths for the first v7 backend slice."""

from __future__ import annotations

import os
from pathlib import Path
import re


BACKEND_DIR = Path(__file__).resolve().parent.parent
V7_DIR = BACKEND_DIR.parent
PACKAGED_PLANNING_DATA_DIR = BACKEND_DIR / "data" / "planning"
PACKAGED_METADATA_CATALOG_PATH = BACKEND_DIR / "data" / "metadata" / "v1" / "student_catalog.json"
PACKAGED_RECOGNITION_ASSET_DIR = BACKEND_DIR / "assets" / "recognition" / "v1"


def _external_asset_dir() -> Path:
    override = os.environ.get("BA_PLANNER_ASSET_DIR")
    if override:
        return Path(override).expanduser()

    user_override = os.environ.get("BA_PLANNER_USER_DIR")
    if user_override:
        return Path(user_override).expanduser() / "assets" / "current"

    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        return Path(local_app_data) / "BA Planner" / "v7" / "assets" / "current"
    return Path.home() / ".ba-planner" / "v7" / "assets" / "current"


DEFAULT_ASSET_DIR = _external_asset_dir()


def resolve_planning_data_dir() -> Path:
    external = DEFAULT_ASSET_DIR / "data" / "planning"
    if external.is_dir():
        return external
    return PACKAGED_PLANNING_DATA_DIR


PLANNING_DATA_DIR = resolve_planning_data_dir()


def resolve_metadata_catalog_path() -> Path:
    override = os.environ.get("BA_PLANNER_METADATA_PATH")
    if override:
        return Path(override).expanduser()
    external = DEFAULT_ASSET_DIR / "data" / "metadata" / "v1" / "student_catalog.json"
    if external.is_file():
        return external
    return PACKAGED_METADATA_CATALOG_PATH


def resolve_recognition_asset_dir() -> Path:
    override = os.environ.get("BA_PLANNER_RECOGNITION_ASSET_DIR")
    if override:
        return Path(override).expanduser()
    return PACKAGED_RECOGNITION_ASSET_DIR


def resolve_extracted_asset_root() -> Path:
    """C5e-6a-0 (D24): recognition assets extracted from the user's own game client."""
    override = os.environ.get("BA_PLANNER_EXTRACTED_ASSET_DIR")
    if override:
        return Path(override).expanduser()
    user_override = os.environ.get("BA_PLANNER_USER_DIR")
    if user_override:
        return Path(user_override).expanduser() / "recognition-assets"
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        return Path(local_app_data) / "BA Planner" / "v7" / "recognition-assets"
    return Path.home() / ".ba-planner" / "v7" / "recognition-assets"


def resolve_synth_cache_root() -> Path:
    """C5e-6b: synthetic recognition templates made from the extracted assets."""
    return resolve_extracted_asset_root().parent / "recognition-synth-cache"


def resolve_plana_cache_root() -> Path:
    # UI display assets are separate from recognition templates and samples. R-44: v2 holds texture, atlas and the
    # motion bundle made from the installed client; the older v1 folder (texture/atlas only) is never read.
    user=os.environ.get('BA_PLANNER_USER_DIR')
    if user:return Path(user).expanduser()/'assets/plana/np0035/v2'
    local=os.environ.get('LOCALAPPDATA')
    root=Path(local)/'BA Planner/v7' if local else Path.home()/'.ba-planner/v7'
    return root/'assets/plana/np0035/v2'


def resolve_repository_root() -> Path:
    override = os.environ.get("BA_PLANNER_STORAGE_ROOT")
    if override:
        return Path(override).expanduser()
    user_override = os.environ.get("BA_PLANNER_USER_DIR")
    if user_override:
        return Path(user_override).expanduser() / "repository"
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        return Path(local_app_data) / "BA Planner" / "v7" / "repository"
    return Path.home() / ".ba-planner" / "v7" / "repository"


# AW-56: a distribution runs the backend from <install root>/app/backend, and an app update replaces app/ as a whole
# (app-staging, app-previous and app-rejected-* are its working names), so user data kept inside one of them is deleted
# by a later update. The rule is contracts/startup-user-data-v1.md "User data location in a distribution"; the release
# launcher applies the same rule, and backend/tests/fixtures/user_data_location/cases-v1.json holds the shared cases.
APP_FOLDERS = ("app", "app-staging", "app-previous")
APP_REJECTED_PREFIX = "app-rejected-"
_FULL_PATH = re.compile(r"[A-Za-z]:[\\/]|[\\/]{2}[^\\/]")


def full_path(value: str) -> bool:
    """A drive letter and separator or a share; never a relative, drive-relative or root-relative value, nor ~."""
    return bool(_FULL_PATH.match(value))


def distribution_root(backend_dir: Path | None = None) -> Path | None:
    """The install root when this backend runs from <install root>/app/backend; None in a source tree or a test."""
    backend = BACKEND_DIR if backend_dir is None else Path(backend_dir)
    if backend.name.casefold() == "backend" and backend.parent.name.casefold() == "app":
        return backend.parent.parent
    return None


def user_data_folders(environ=None) -> tuple[Path, Path]:
    """The user folder and the account store, chosen as user_state_migration.user_root and resolve_repository_root."""
    environ = os.environ if environ is None else environ
    if environ.get("BA_PLANNER_USER_DIR"):
        user = Path(environ["BA_PLANNER_USER_DIR"]).expanduser()
    else:
        local_app_data = environ.get("LOCALAPPDATA")
        user = (Path(local_app_data) / "BA Planner" if local_app_data else Path.home() / ".ba-planner") / "v7"
    storage = environ.get("BA_PLANNER_STORAGE_ROOT")
    return user, (Path(storage).expanduser() if storage else user / "repository")


def _plain(path) -> str:
    text = str(path)
    if text[:8].casefold() == "\\\\?\\unc\\":
        return "\\\\" + text[8:]
    if text[:4] in ("\\\\?\\", "\\\\.\\"):
        return text[4:]
    return text


def _inside_app(folder, root: Path) -> bool:
    # The actual location: realpath resolves . and .. and follows junctions, symbolic links, substituted drives and
    # short names in the part of the path that exists; relpath compares without regard to letter case.
    actual, base = os.path.realpath(_plain(folder)), os.path.realpath(_plain(root))
    try:
        relative = os.path.relpath(actual, base)
    except ValueError:  # another drive or share
        return False
    first = Path(relative).parts[0].casefold() if relative != os.curdir else ""
    return first != os.pardir and (first in APP_FOLDERS or first.startswith(APP_REJECTED_PREFIX))


def user_data_location_problem(environ=None, *, backend_dir: Path | None = None) -> str | None:
    """AW-56: "not_full_path" or "inside_app" when the user folder or the account store breaks the rule, else None."""
    environ = os.environ if environ is None else environ
    root = distribution_root(backend_dir)
    if root is None:
        return None
    given = [environ.get("BA_PLANNER_USER_DIR"), environ.get("BA_PLANNER_STORAGE_ROOT")]
    if not given[0]:
        given.append(environ.get("LOCALAPPDATA"))  # the default user folder is derived from it
    if any(value and not full_path(value) for value in given):
        return "not_full_path"
    if any(_inside_app(folder, root) for folder in user_data_folders(environ)):
        return "inside_app"
    return None


def resolve_v6_root() -> Path:
    override = os.environ.get("BA_PLANNER_V6_DIR")
    if override:
        return Path(override).expanduser()
    candidates = (
        V7_DIR.parent / "v6",
        V7_DIR.parent.parent / "v6",
    )
    for candidate in candidates:
        if (candidate / "config.json").is_file():
            return candidate
    return candidates[0]

