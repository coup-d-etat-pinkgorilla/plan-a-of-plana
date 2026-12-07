"""Bind the two saved-screen tests to the same fake client as the other versioned-asset tests."""
from functools import wraps
import sys
import unittest
from unittest.mock import patch
from core.recognition_assets import RecognitionAssetCatalog
from versioned_catalog_fixture import VersionedCatalogCase

def versioned_screen_test(method):
    @wraps(method)
    def run(case):
        class Fixture(VersionedCatalogCase,unittest.TestCase):
            pass
        case.addCleanup(Fixture.doClassCleanups)
        Fixture.setUpClass()
        def catalog():
            return RecognitionAssetCatalog(Fixture.asset_dir,game_finder=lambda:Fixture.game_dir)
        with patch.object(sys.modules[method.__module__],"RecognitionAssetCatalog",catalog), \
             patch.object(case,"catalog",catalog(),create=True):
            return method(case)
    return run
