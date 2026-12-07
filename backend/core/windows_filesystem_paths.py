"""Absolute filesystem paths that support long local and UNC names on Windows."""
import ntpath
import os
from pathlib import Path


def windows_extended_name(absolute):
    """Normalize before the prefix: extended Win32 paths bypass normalization."""
    name = ntpath.normpath(str(absolute))
    if name.startswith('\\\\?\\'):
        return name
    if not ntpath.isabs(name):
        raise ValueError('extended paths must be absolute')
    if name.startswith('\\\\'):
        return '\\\\?\\UNC\\' + name[2:]
    drive, tail = ntpath.splitdrive(name)
    if len(drive) != 2 or drive[1] != ':' or not tail.startswith('\\'):
        raise ValueError('extended path needs an absolute drive or UNC share')
    return '\\\\?\\' + name


def filesystem_path(path):
    path = Path(path).absolute()
    return Path(windows_extended_name(path)) if os.name == 'nt' else path
