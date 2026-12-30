import json
import math
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time
import unittest

import numpy as np
from PySide6 import QtCore, QtGui, QtTest, QtWidgets as W

from neuro_sim.app import NeuroSimWindow, RoundedPanel, STYLE
from neuro_sim.control import ControlSample, ControlSession
from neuro_sim.raster import Rasterizer

MODULE = Path(__file__).resolve().parents[1]


class ControlTests(unittest.TestCase):
    def test_decode_and_strict_rejections(self):
        self.assertEqual(ControlSample.decode("drive", .7).activation, (.7,) * 4)
        value = {"version": 1, "sequence": 0, "drive": .8, "activation": [0, .2, .5, 1]}
        self.assertEqual(ControlSample.decode("control", value).drive, .8)
        for invalid in (None, True, "1", -1, 1.1, math.nan, math.inf, [], {}):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                ControlSample.decode("drive", invalid)
        for change in ({"version": 2}, {"version": True}, {"sequence": .2}, {"sequence": -1},
                       {"sequence": 2**53}, {"activation": [1]}, {"activation": [0, 0, 0, True]},
                       {"drive": "0.8"}, {"target": "another-instance"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                ControlSample.decode("control", {**value, **change})

    def test_timeout_recovery_sequence_and_independence(self):
        now = [0.]
        a, b = ControlSession(lambda: now[0]), ControlSession(lambda: now[0])
        a.mode = b.mode = "external"
        a.running = True
        self.assertTrue(a.receive("control", {"version": 1, "sequence": 0, "drive": 1}))
        a.tick(.1)
        self.assertGreater(a.progress, 0)
        self.assertEqual(b.progress, 0)
        self.assertFalse(a.receive("control", {"version": 1, "sequence": 0, "drive": 1}))
        self.assertIn("Ошибка", a.status)
        self.assertEqual(a.drive, 0)
        self.assertTrue(a.receive("control", {"version": 1, "sequence": 1, "drive": .8}))
        now[0] = 2
        before = a.progress
        a.tick(.1)
        self.assertEqual(a.progress, before)
        np.testing.assert_array_equal(a.activation, np.zeros(4))
        self.assertIn("прерван", a.status)
        a.reset()
        a.mode = "external"
        self.assertEqual(a.sequence, -1)
        self.assertIn("Ожидание", a.status)

    def test_demo_explicit_pause_reset_and_cube_cycle(self):
        session = ControlSession()
        self.assertEqual(session.mode, "demo")
        session.mode = "demo"
        session.tick(.1)
        paused_position = session.spectrum_position
        self.assertEqual(session.spectrum_position, paused_position)
        session.running = True
        for _ in range(650):
            session.tick(.1)
        self.assertGreater(session.spectrum_position, 0)
        self.assertLess(session.spectrum_position, session.spectrum.duration)
        self.assertGreaterEqual(session.progress, 3)
        self.assertEqual(session.spectrum.db.shape, (1201, 61))
        session.running = False
        elapsed = session.spectrum_position
        session.tick(.1)
        self.assertEqual(session.spectrum_position, elapsed)
        session.reset()
        self.assertEqual(session.progress, 0)


class RasterTests(unittest.TestCase):
    def test_parallel_tiles_keep_global_pixel_rows(self):
        # Force the threaded path: many triangles and more than 120,000 pixels.
        raster = Rasterizer()
        xy = np.tile(np.array([[[10., 300.], [390., 300.], [200., 390.]]]), (4001, 1, 1))
        depth = np.ones((len(xy), 3))
        colors = np.tile(np.array([[220., 100., 40.]]), (len(xy), 1))
        light = np.ones((len(xy), 3))
        image = raster.render_shaded(xy, depth, colors, light, 400, 400)
        self.assertEqual(image.pixelColor(200, 330).red(), 220)
        self.assertEqual(image.pixelColor(200, 10).alpha(), 0)


class WindowTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = W.QApplication.instance() or W.QApplication([])
        cls.app.setStyle("Fusion")
        cls.app.setStyleSheet(STYLE)

    def setUp(self):
        self.window = NeuroSimWindow()
        self.window.show()
        self.app.processEvents()

    def tearDown(self):
        self.window.timer.stop()
        self.window.close()
        self.window.deleteLater()
        self.app.processEvents()

    def click(self, button):
        QtTest.QTest.mouseClick(button, QtCore.Qt.MouseButton.LeftButton)
        self.app.processEvents()

    def test_all_controls_and_camera_keyboard(self):
        w = self.window
        for index, tab in enumerate(w.tabs):
            self.click(tab)
            self.assertEqual(w.stack.currentIndex(), index)
            self.assertTrue(tab.isChecked())
        self.assertEqual(len(w.game.findChildren(type(w.simulation.brain))), 0)
        w.source.setCurrentIndex(1)
        self.assertEqual(w.session.mode, "demo")
        self.click(w.play)
        self.assertTrue(w.session.running)
        self.click(w.play)
        self.assertFalse(w.session.running)
        w.set_tab(1)
        for scene, reset in ((w.simulation.brain, w.brain_reset), (w.simulation.robot, w.robot_reset)):
            scene.setFocus()
            before = scene.yaw
            QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Right)
            self.assertNotEqual(scene.yaw, before)
            QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Plus)
            self.assertGreater(scene.zoom, 1)
            w.set_tab(2)
            self.click(reset)
            self.assertEqual(scene.zoom, 1)
            self.assertEqual(scene.yaw, scene.default_camera[0])
            w.set_tab(1)
        w.set_tab(2)
        self.click(w.fullscreen)
        self.assertTrue(w.isFullScreen())
        QtTest.QTest.keyClick(w, QtCore.Qt.Key.Key_Escape)
        self.assertFalse(w.isFullScreen())
        w.session.progress = 1
        self.click(w.reset)
        self.assertEqual(w.session.progress, 0)
        w.source.setCurrentIndex(0)
        self.assertEqual(w.session.mode, "external")
        w.play.setFocus()
        QtTest.QTest.keyClick(w.play, QtCore.Qt.Key.Key_Return)
        self.assertTrue(w.session.running)
        QtTest.QTest.keyClick(w.play, QtCore.Qt.Key.Key_Space)
        self.assertFalse(w.session.running)

    def test_responsive_states_and_screenshots(self):
        w = self.window
        output = Path("/tmp/opencode/neuro-sim-shots")
        output.mkdir(exist_ok=True)
        for width in (360, 390, 600, 800, 1344):
            w.resize(width, 756)
            for index in range(3):
                w.set_tab(index)
                self.app.processEvents()
                page = w.stack.currentWidget()
                if isinstance(page, W.QScrollArea):
                    self.assertEqual(page.horizontalScrollBar().maximum(), 0, (width, index))
                self.assertLessEqual(w.header.minimumSizeHint().width(), width)
                w.grab().save(str(output / f"{width}-tab-{index}.png"))
        w.source.setCurrentIndex(0)
        self.assertIn("Ожидание", w.session.status)
        w.session.receive("drive", "invalid")
        w.tick()
        self.assertIn("Ошибка", w.settings_status.text())
        w.session.receive("drive", .7)
        w.tick()
        self.assertIn("подключён", w.settings_status.text())

    def test_text_free_simulation_and_rounded_viewport_clipping(self):
        w = self.window
        w.set_tab(1)
        self.app.processEvents()
        self.assertEqual(w.simulation.findChildren(W.QLabel), [])
        self.assertEqual(len(w.simulation.findChildren(RoundedPanel)), 2)
        panels = [(1, panel) for panel in w.simulation.findChildren(RoundedPanel)]
        panels.append((0, w.game_area))
        for index, panel in panels:
            w.set_tab(index)
            self.app.processEvents()
            self.assertFalse(panel.mask().contains(QtCore.QPoint(0, 0)))
            self.assertTrue(panel.mask().contains(panel.rect().center()))
        for mode in (0, 1):
            w.source.setCurrentIndex(mode)
            w.session.receive("drive", "invalid")
            w.tick()
            self.assertEqual(w.simulation.findChildren(W.QLabel), [])

    def test_spectrogram_overlay_is_live_and_tracks_looping_playback(self):
        w = self.window
        self.assertEqual(w.session.mode, "demo")
        self.assertEqual(w.session.spectrum.db.shape, (1201, 61))
        self.assertAlmostEqual(w.session.spectrum.duration, 60., places=1)
        self.assertGreater(w.simulation.scope.width(), 176)
        w.set_tab(1)
        self.app.processEvents()
        self.assertTrue(w.simulation.scope.geometry().intersects(w.simulation.brain.geometry()))
        self.assertGreater(w.simulation.scope.width(), 180)
        self.assertLessEqual(w.simulation.scope.width(), 280)
        self.assertLessEqual(w.simulation.scope.height(), 100)
        self.assertEqual(w.simulation.scope.styleSheet(), "background: transparent;")
        scope = w.simulation.scope
        scope.grab()
        cached_layer = scope._graph_layer
        scope.session.spectrum_position += .1
        scope.grab()
        self.assertIs(scope._graph_layer, cached_layer)
        w.resize(390, 756)
        self.app.processEvents()
        self.assertLessEqual(w.simulation.scope.width(), 196)
        self.assertLessEqual(w.simulation.scope.height(), 86)
        self.assertLess(w.simulation.scope.width(), w.simulation.brain.width())
        w.resize(1344, 756)
        self.app.processEvents()
        before = w.session.spectrum_position
        w.session.spectrum_position = 2.5
        before = w.session.spectrum_position
        w.session.running = True
        w.session.tick(1.)
        w.tick()
        self.assertNotEqual(w.session.spectrum_position, before)
        self.assertGreater(w.session.spectrum_position, 2.5)
        self.assertLess(w.session.spectrum_position, 2.8)
        self.assertGreater(w.session.progress, 0.)
        position = w.session.spectrum_position
        w.session.spectrum_position = 59.95
        w.session.running = True
        w.session.tick(.1)
        self.assertLess(w.session.spectrum_position, 1.)
        self.assertNotEqual(w.session.spectrum_position, position)
        self.assertGreaterEqual(w.session.progress, 3.)

    def test_managed_close_pauses_and_hides(self):
        w = self.window
        w.managed = True
        w.session.running = True
        w.close()
        self.assertFalse(w.isVisible())
        self.assertFalse(w.session.running)
        w.managed = False


class ProtocolTests(unittest.TestCase):
    def test_real_stdio_ready_input_error_recovery_and_eof(self):
        process = subprocess.Popen([sys.executable, str(MODULE / "payload/main.py"), "--qualia"],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            def read():
                ready, _, _ = select.select([process.stdout], [], [], 15)
                self.assertTrue(ready, "No protocol frame")
                return json.loads(process.stdout.readline())
            def send(frame):
                process.stdin.write((json.dumps(frame) + "\n").encode())
                process.stdin.flush()
            self.assertEqual(read()["type"], "ready")
            send({"type": "init", "protocol": 1, "instanceId": "test-a", "parameters": {}})
            self.assertIn("Ожидание", read()["values"]["status"])
            send({"type": "input", "port": "drive", "value": .8})
            self.assertIn("подключён", read()["values"]["status"])
            send({"type": "input", "port": "control", "value": {"version": 2, "sequence": 0, "drive": .8}})
            self.assertIn("Ошибка", read()["values"]["status"])
            send({"type": "input", "port": "drive", "value": .4})
            self.assertIn("подключён", read()["values"]["status"])
            process.stdin.close()
            self.assertEqual(process.wait(timeout=10), 0)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
            process.stdout.close()
            process.stderr.close()


if __name__ == "__main__":
    unittest.main()
