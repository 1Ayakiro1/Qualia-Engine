import io
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch
import zipfile

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
import numpy as np
from nerve_gears.model import Simulation, Spectrum, Timeline, demo, load
from nerve_gears.manipulation import (BOUNDS, CUBE_SIZE, GRAVITY, SOURCES, TARGETS,
                                     CubeWorld, Manipulation, command_pose)


class ModelTests(unittest.TestCase):
    def test_clock_pause_loop_speed_and_seek(self):
        now = [0.]
        clock = Timeline(10, lambda: now[0])
        clock.play(True)
        now[0] += 2
        self.assertEqual(clock.tick(), 2)
        clock.set_speed(2)
        now[0] += 2
        self.assertEqual(clock.tick(), 6)
        clock.play(False)
        now[0] += 10
        self.assertEqual(clock.tick(), 6)
        clock.seek(9)
        clock.play(True)
        now[0] += 2
        self.assertEqual(clock.tick(), 3)
        clock.loop = False
        now[0] += 10
        self.assertEqual(clock.tick(), 10)
        self.assertFalse(clock.playing)
        clock.play(True)
        self.assertEqual(clock.position, 0)
        with self.assertRaises(ValueError):
            clock.seek(float("nan"))

    def test_spectrum_mapping_is_deterministic_continuous_and_not_a_timer(self):
        spectrum = demo()
        sim = Simulation(spectrum)
        values = [sim.at(t)[1] for t in np.linspace(0, spectrum.duration, 2000)]
        self.assertTrue(np.all(np.diff(values) >= 0))
        self.assertGreater(values[-1], 2)
        a, progress, _ = sim.at(15.3)
        sim.at(40)
        np.testing.assert_array_equal(a, sim.at(15.3)[0])
        self.assertEqual(progress, sim.at(15.3)[1])
        constant = Spectrum(np.full((100, 61), -20.), np.arange(61), .1, "constant")
        still = Simulation(constant)
        self.assertEqual(still.at(9)[1], 0)
        for index in range(1, 100):
            edge = spectrum.step * (index - .5)
            self.assertLess(abs(sim.at(edge + 1e-7)[1] - sim.at(edge - 1e-7)[1]), 1e-5)

    def test_three_cube_transfer_and_seek_replay(self):
        world = Manipulation(Simulation(demo()))
        initial = world.at(0)
        np.testing.assert_array_equal(initial.cubes, SOURCES)
        carried = world.at(8)
        self.assertEqual(carried.held, 0)
        np.testing.assert_array_equal(carried.cubes[0], carried.hand)
        released = world.at(11)
        final = world.at(60)
        self.assertEqual(final.delivered, 3)
        np.testing.assert_allclose(final.cubes, TARGETS, atol=.002)
        for t in (8, 10, 30, 5, 60):
            frame = world.at(t)
            fresh = Manipulation(Simulation(demo())).at(t)
            np.testing.assert_array_equal(frame.cubes, fresh.cubes)
            self.assertEqual(frame.held, fresh.held)
        for boundary in [cube + phase for cube in range(3) for phase in BOUNDS]:
            np.testing.assert_allclose(command_pose(boundary - 1e-7)[0], command_pose(boundary + 1e-7)[0], atol=1e-4)

    def test_gravity_contact_and_weak_grip(self):
        world = CubeWorld()
        world.positions[0, 2] += .2
        z = world.positions[0, 2]
        world.step(0., 0., .01)
        self.assertAlmostEqual(world.velocities[0, 2], -GRAVITY * .01)
        self.assertAlmostEqual(world.positions[0, 2], z - GRAVITY * .01**2)
        for _ in range(200):
            world.step(0., 0., .01)
        self.assertAlmostEqual(world.positions[0, 2], SOURCES[0, 2])
        world = CubeWorld()
        frame = None
        for progress in np.arange(0, .40, .0005):
            frame = world.step(progress, 1., .01)
        self.assertEqual(frame.held, 0)
        old = frame.cubes[0, 2]
        frame = world.step(.40, .02, .01)
        self.assertEqual(frame.held, -1)
        self.assertIn("Проскальзывание", frame.stage)
        for _ in range(100):
            frame = world.step(.4, .02, .01)
        self.assertLess(frame.cubes[0, 2], old)
        world.positions[1] = world.positions[0]
        frame = world.step(.4, 0., .01)
        self.assertTrue(np.any(np.abs(frame.cubes[0] - frame.cubes[1]) >= CUBE_SIZE - 1e-8))

    def test_synthetic_spectrum_has_angular_reproducible_ramps(self):
        source = demo(noise=0)
        sim = Simulation(source)
        line = sim.band_db[:, 1:3].mean(axis=1)
        for start in (2., 20., 38.):
            for a, b in ((start - .8, start), (start + 12, start + 12.8)):
                ramp = line[round(a / source.step):round(b / source.step) + 1]
                self.assertGreater(abs(ramp[-1] - ramp[0]), 15)
                np.testing.assert_allclose(np.diff(ramp, n=2), 0, atol=1e-10)
        self.assertLess(np.max(np.abs(np.diff(line))), 2)
        np.testing.assert_array_equal(demo().db, demo().db)
        self.assertGreater(np.std(demo().db - source.db), .05)
        self.assertEqual(sim.at(60)[1], 3)

    def test_panda_asset_and_inverse_kinematics(self):
        import hashlib
        from nerve_gears.panda import ASSETS, PandaRig, joints_at
        rig = PandaRig()
        self.assertEqual(rig.metadata["license"], "Apache-2.0")
        self.assertEqual(hashlib.sha256((ASSETS / "panda.npz").read_bytes()).hexdigest(), rig.metadata["assetSha256"])
        self.assertGreater(sum(len(mesh) for mesh, _ in rig.meshes), 15000)
        for progress in np.linspace(0, 3, 100):
            joints = joints_at(progress)
            self.assertTrue(np.all(joints >= rig.limits[:, 0]))
            self.assertTrue(np.all(joints <= rig.limits[:, 1]))
            _, tool, rotation, _, _ = rig.forward(joints)
            np.testing.assert_allclose(tool, command_pose(progress)[0], atol=.003)
            self.assertLess(rotation[2, 2], -.99)

    def test_demo_noise_is_visible_common_mode_and_reproducible(self):
        clean, noisy = demo(noise=0), demo()
        error = noisy.db - clean.db
        self.assertGreater(np.std(error.mean(axis=1)), .7)
        self.assertGreater(np.corrcoef(error[:, 10], error[:, 20])[0, 1], .5)
        np.testing.assert_array_equal(noisy.db, demo().db)
        self.assertTrue(np.isfinite(noisy.db).all())

    def test_demo_has_band_specific_irregular_fluctuations(self):
        clean, noisy = Simulation(demo(noise=0)), Simulation(demo())
        residual = noisy.band_db[:, 1:3] - clean.band_db[:, 1:3]
        self.assertGreater(np.std(np.diff(residual, axis=0)), 2.)
        self.assertGreater(np.std(residual[:, 0] - residual[:, 1]), .6)
        self.assertGreater(np.std(np.convolve(residual[:, 0], np.ones(20) / 20, mode="valid")), .5)

    def test_bounded_import_and_rejection(self):
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
            root = Path(directory)
            path = root / "данные.npz"
            source = demo()
            np.savez_compressed(path, power_db=source.db, frequencies=source.frequencies, time_step=source.step)
            reopened = load(path)
            np.testing.assert_array_equal(reopened.db, source.db)
            self.assertFalse(reopened.synthetic)
            csv = root / "signal.csv"
            csv.write_text("time_s,8,10,12,14,16\n0,-20,-18,-22,-21,-19\n0.1,-19,-17,-21,-19,-18\n")
            self.assertEqual(load(csv).db.shape, (2, 5))
            csv.write_text("time_s,8,10,12,14,16\n0,-20,-18,-22,-21,-19\n0,-19,-17,-21,-19,-18\n")
            with self.assertRaises(ValueError):
                load(csv)
            for bad in (np.full((2, 61), np.nan), np.array([[{}]], dtype=object)):
                np.savez(path, power_db=bad, frequencies=np.arange(61), time_step=.1)
                with self.assertRaises(ValueError):
                    load(path)
            header = io.BytesIO()
            np.lib.format.write_array_header_1_0(header, {"descr": "<f8", "fortran_order": False, "shape": (10**12, 61)})
            with zipfile.ZipFile(path, "w") as archive:
                archive.writestr("power_db.npy", header.getvalue())
            with self.assertRaises(ValueError):
                load(path)

    def test_offset_gap_and_invalid_axes(self):
        source = demo()
        source.offset = 5
        sim = Simulation(source)
        np.testing.assert_array_equal(sim.at(1)[0], np.zeros(4))
        self.assertEqual(sim.at(1)[1], 0)
        for frequencies in (np.arange(61)[::-1], np.arange(61) ** 2):
            with self.assertRaises(ValueError):
                Spectrum(source.db, frequencies, .1, "bad")


class UiTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from PySide6 import QtWidgets as W
        from nerve_gears.app import STYLE
        cls.app = W.QApplication.instance() or W.QApplication([])
        cls.app.setStyle("Fusion")
        cls.app.setStyleSheet(STYLE)

    def make_window(self):
        from nerve_gears.app import NerveGearsWindow
        window = NerveGearsWindow()
        window.timer.stop()
        self.addCleanup(window.close)
        return window

    def test_graph_connects_samples_without_steps_or_curves(self):
        from nerve_gears.spectrum_view import SpectrogramView
        view = SpectrogramView()
        source = Spectrum(np.array([[-20.] * 5, [-5.] * 5, [-15.] * 5]),
                          np.array((8, 10, 12, 14, 16)), 1., "Ломаная")
        view.set_data(source)
        path = view.line_path(view.plot_rect())
        points = [path.elementAt(i) for i in range(path.elementCount())]
        self.assertEqual(len(points), 4)
        self.assertTrue(all(point.isLineTo() for point in points[1:]))
        self.assertTrue(all(b.x > a.x for a, b in zip(points, points[1:])))
        self.assertNotEqual(points[0].y, points[1].y)
        self.assertNotEqual(points[1].y, points[2].y)

    def test_electrode_10_20_positions_and_activation_states(self):
        from nerve_gears.electrodes import ELECTRODES, ElectrodePanel
        panel = ElectrodePanel()
        self.addCleanup(panel.close)
        self.assertEqual(len(ELECTRODES), 16)
        names = [row[0] for row in ELECTRODES]
        self.assertEqual(names, ["Fp1", "Fp2", "F3", "Fz", "F4", "C3", "Cz", "C4",
                                 "P3", "Pz", "P4", "O1", "Oz", "O2", "T3", "T4"])
        positions = {name: (x, y) for name, x, y in ELECTRODES}
        self.assertLess(positions["Fp1"][1], positions["F3"][1])
        self.assertLess(positions["F3"][1], positions["Cz"][1])
        self.assertLess(positions["Cz"][1], positions["Pz"][1])
        self.assertLess(positions["Pz"][1], positions["Oz"][1])
        for left, right in (("Fp1", "Fp2"), ("F3", "F4"), ("C3", "C4"),
                            ("P3", "P4"), ("O1", "O2"), ("T3", "T4")):
            self.assertAlmostEqual(positions[left][0], -positions[right][0])
            self.assertAlmostEqual(positions[left][1], positions[right][1])
        panel.set_state(8, np.ones(4))
        active = panel.view.values.copy()
        self.assertGreater(np.count_nonzero(active >= .34), 8)
        panel.set_state(0, np.zeros(4))
        self.assertLess(np.max(panel.view.values), .2)
        self.assertFalse(hasattr(panel, "channel"))
        self.assertFalse(hasattr(panel.view, "signal"))

    def test_electrode_click_and_keyboard_select_exactly_one(self):
        from PySide6 import QtCore, QtTest
        from nerve_gears.electrodes import ELECTRODES, ElectrodePanel
        panel = ElectrodePanel()
        self.addCleanup(panel.dismiss)
        panel.set_state(8, np.ones(4))
        panel.show()
        self.app.processEvents()
        for index, button in enumerate(panel.view.buttons):
            QtTest.QTest.mouseClick(button, QtCore.Qt.MouseButton.LeftButton)
            self.assertEqual(panel.view.selected, index)
            self.assertEqual(sum(b.isChecked() for b in panel.view.buttons), 1)
            self.assertEqual(panel.view._button_states.count("selected"), 1)
            self.assertEqual(button.size().width(), 44)
        panel.view.select_channel(3)
        self.assertTrue(panel.view.buttons[3].isChecked())
        panel.view.buttons[5].setFocus()
        QtTest.QTest.keyClick(panel.view.buttons[5], QtCore.Qt.Key.Key_Space)
        self.assertEqual(panel.view.selected, 5)
        panel.view.buttons[6].setFocus()
        QtTest.QTest.keyClick(panel.view.buttons[6], QtCore.Qt.Key.Key_Return)
        self.assertEqual(panel.view.selected, 6)
        self.assertTrue(panel.isVisible())
        panel.set_state(0, np.zeros(4))
        self.assertEqual(panel.view._button_states.count("quiet"), 15)
        self.assertEqual(panel.view._button_states.count("selected"), 1)

    def test_three_spectral_streams_and_activity_gradients(self):
        from PySide6 import QtCore, QtGui, QtTest
        from nerve_gears.spectrum_view import SpectrogramView
        from nerve_gears.signal_style import ACTIVE, QUIET, activity_pen
        view = SpectrogramView()
        source = demo()
        view.set_data(source)
        self.assertEqual(len(view.streams), 3)
        self.assertEqual(len(set(view.STREAM_OPACITIES)), 3)
        self.assertEqual(max(view.STREAM_OPACITIES), 1.)
        requested = []
        view.seekRequested.connect(requested.append)
        view.show()
        self.addCleanup(view.close)
        self.app.processEvents()
        for index, (lo, hi) in enumerate(((8, 30), (8, 13), (13, 30))):
            selected = source.db[:, (source.frequencies >= lo) & (source.frequencies < hi)]
            np.testing.assert_allclose(view.streams[index][1], 10 * np.log10(np.mean(10 ** (selected / 10), axis=1)))
            lane = view.stream_rect(index)
            path = view.line_path(lane, index)
            self.assertTrue(all(path.elementAt(i).isLineTo() for i in range(1, path.elementCount())))
            self.assertEqual(lane, view.plot_rect())
            QtTest.QTest.mouseClick(view, QtCore.Qt.MouseButton.LeftButton, pos=lane.center().toPoint())
            self.assertAlmostEqual(requested[-1], source.start + (source.duration - source.start) / 2, delta=.2)
        rect = QtCore.QRectF(0, 0, 100, 100)
        for bipolar in (False, True):
            image = QtGui.QImage(100, 100, QtGui.QImage.Format.Format_RGB32)
            image.fill(QtGui.QColor("#242424"))
            painter = QtGui.QPainter(image)
            painter.setPen(activity_pen(rect, bipolar=bipolar, width=3))
            painter.drawLine(50, 0, 50, 99)
            painter.end()
            self.assertLess(abs(image.pixelColor(50, 0).red() - QtGui.QColor(ACTIVE).red()), 4)
            if bipolar:
                self.assertLess(abs(image.pixelColor(50, 50).red() - QtGui.QColor(QUIET).red()), 4)
                self.assertGreater(image.pixelColor(50, 99).red(), image.pixelColor(50, 50).red())

    def test_electrode_map_fits_head_and_buttons_do_not_overlap(self):
        from nerve_gears.electrodes import ELECTRODES, ElectrodePanel
        panel = ElectrodePanel()
        self.addCleanup(panel.dismiss)
        panel.show()
        for width, height in ((320, 400), (360, 520), (436, 580)):
            panel.view.resize(width, height)
            self.app.processEvents()
            centers = np.array([[b.x() + 22, b.y() + 22] for b in panel.view.buttons])
            rect = panel.view.head_rect()
            self.assertGreater(rect.width(), 0)
            self.assertGreater(rect.height(), rect.width())
            distances = np.linalg.norm(centers[:, None] - centers[None, :], axis=2)
            np.fill_diagonal(distances, np.inf)
            self.assertGreaterEqual(distances.min(), 44)
            for button in panel.view.buttons:
                self.assertGreaterEqual(button.x(), 0)
                self.assertLessEqual(button.geometry().right(), panel.view.width())
                self.assertGreaterEqual(button.y(), 0)
                self.assertLessEqual(button.geometry().bottom(), panel.view.height())
            by_name = {row[0]: centers[index] for index, row in enumerate(ELECTRODES)}
            self.assertLess(by_name["Fp1"][1], by_name["Cz"][1])
            self.assertLess(by_name["Cz"][1], by_name["Oz"][1])
            image = panel.view.grab().toImage()
            self.assertFalse(image.isNull())
            # The central guides and filled head are visible in the background.
            self.assertNotEqual(image.pixelColor(round(rect.center().x()), round(rect.center().y())).name(), "#242424")

    def test_electrode_panel_toggle_keyboard_pause_and_narrow_layout(self):
        from PySide6 import QtCore, QtTest
        window = self.make_window()
        window.show()
        self.app.processEvents()
        QtTest.QTest.mouseClick(window.electrodes_button, QtCore.Qt.MouseButton.LeftButton)
        self.assertTrue(window.electrodes.isVisible())
        self.assertTrue(window.electrodes_button.isChecked())
        window.seek(8)
        self.assertEqual(window.electrodes.view.position, 8)
        selected = window.electrodes.view.selected
        window.tick()
        self.assertEqual(selected, window.electrodes.view.selected)
        QtTest.QTest.keyClick(window.electrodes, QtCore.Qt.Key.Key_Escape)
        self.assertFalse(window.electrodes.isVisible())
        self.assertFalse(window.electrodes_button.isChecked())
        QtTest.QTest.keyClick(window.electrodes_button, QtCore.Qt.Key.Key_Return)
        self.assertTrue(window.electrodes.isVisible())
        QtTest.QTest.keyClick(window.electrodes, QtCore.Qt.Key.Key_Escape)
        self.assertFalse(window.electrodes.isVisible())
        window.toggle_electrodes()
        window.electrodes.close()
        self.assertFalse(window.electrodes_button.isChecked())
        for width in (390, 600, 1024, 1440):
            window.resize(width, 900)
            self.app.processEvents()
            window.toggle_electrodes()
            self.app.processEvents()
            self.assertLessEqual(window.electrodes.width(), width)
            self.assertFalse(window.electrodes.grab().isNull())
            window.electrodes.dismiss()
        window.toggle_electrodes()
        window.close()
        self.assertFalse(window.electrodes.isVisible())

    def test_controls_mouse_keyboard_and_responsive_layout(self):
        from PySide6 import QtCore, QtTest, QtWidgets as W
        window = self.make_window()
        window.show()
        self.app.processEvents()
        QtTest.QTest.mouseClick(window.play_button, QtCore.Qt.MouseButton.LeftButton)
        self.assertTrue(window.timeline.playing)
        QtTest.QTest.mouseClick(window.play_button, QtCore.Qt.MouseButton.LeftButton)
        self.assertFalse(window.timeline.playing)
        window.position.setValue(5000)
        self.assertAlmostEqual(window.timeline.position, window.timeline.duration / 2, places=3)
        QtTest.QTest.mouseClick(window.restart_button, QtCore.Qt.MouseButton.LeftButton)
        self.assertEqual(window.timeline.position, 0)
        QtTest.QTest.mouseClick(window.settings_button, QtCore.Qt.MouseButton.LeftButton)
        self.app.processEvents()
        self.assertTrue(window.settings.isVisible())
        QtTest.QTest.mouseClick(window.loop, QtCore.Qt.MouseButton.LeftButton, pos=QtCore.QPoint(10, 20))
        self.assertFalse(window.timeline.loop)
        window.speed.setCurrentIndex(3)
        self.assertEqual(window.timeline.speed, 2)
        window.seek(20)
        QtTest.QTest.mouseClick(window.stop_button, QtCore.Qt.MouseButton.LeftButton)
        self.assertEqual(window.timeline.position, 0)
        old = window.brain.yaw
        window.brain.setFocus()
        QtTest.QTest.keyClick(window.brain, QtCore.Qt.Key.Key_Right)
        self.assertNotEqual(old, window.brain.yaw)
        QtTest.QTest.mouseClick(window.brain_reset, QtCore.Qt.MouseButton.LeftButton)
        self.assertEqual(window.brain.yaw, window.brain.default_camera[0])
        old = window.robot.yaw
        window.robot.setFocus()
        QtTest.QTest.keyClick(window.robot, QtCore.Qt.Key.Key_Left)
        self.assertNotEqual(old, window.robot.yaw)
        QtTest.QTest.mouseClick(window.robot_reset, QtCore.Qt.MouseButton.LeftButton)
        self.assertEqual(window.robot.yaw, window.robot.default_camera[0])
        QtTest.QTest.mouseClick(window.auto_rotate, QtCore.Qt.MouseButton.LeftButton, pos=QtCore.QPoint(10, 20))
        self.assertFalse(window.auto_rotate.isChecked())
        QtTest.QTest.mouseClick(window.fullscreen, QtCore.Qt.MouseButton.LeftButton)
        self.assertTrue(window.isFullScreen())
        QtTest.QTest.keyClick(window, QtCore.Qt.Key.Key_Escape)
        self.assertFalse(window.isFullScreen())
        window.show_settings()
        QtTest.QTest.keyClick(window.settings, QtCore.Qt.Key.Key_Escape)
        self.assertFalse(window.settings.isVisible())
        window.seek(0)
        QtTest.QTest.mouseClick(window.heat, QtCore.Qt.MouseButton.LeftButton, pos=QtCore.QPoint(window.heat.width() // 2, 80))
        self.assertGreater(window.timeline.position, 1)
        window.show_settings()
        QtTest.QTest.mouseClick(window.demo_button, QtCore.Qt.MouseButton.LeftButton)
        self.assertTrue(window.spectrum.synthetic)
        self.assertEqual(window.timeline.position, 0)
        for width in (1440, 1024, 800, 600, 390):
            window.resize(width, 900)
            self.app.processEvents()
            self.assertLessEqual(window.centralWidget().horizontalScrollBar().maximum(), 0, f"overflow at {width}")
            self.assertFalse(window.grab().isNull())
        window.show_settings()
        self.app.processEvents()
        buttons = window.findChildren(W.QPushButton)
        self.assertTrue(all(button.height() >= 44 for button in buttons))
        QtTest.QTest.mouseClick(window.settings_close, QtCore.Qt.MouseButton.LeftButton)
        self.assertFalse(window.settings.isVisible())

    def test_mouse_rotation_zoom_pause_and_independent_windows(self):
        from PySide6 import QtCore, QtGui, QtTest
        first, second = self.make_window(), self.make_window()
        first.show()
        self.app.processEvents()
        first.seek(17)
        self.assertEqual(second.timeline.position, 0)
        self.assertNotEqual(first.robot.progress, second.robot.progress)
        for scene in (first.brain, first.robot):
            old = scene.yaw
            start, end = QtCore.QPoint(60, 60), QtCore.QPoint(110, 90)
            QtTest.QTest.mousePress(scene, QtCore.Qt.MouseButton.LeftButton, pos=start)
            QtTest.QTest.mouseMove(scene, end)
            QtTest.QTest.mouseRelease(scene, QtCore.Qt.MouseButton.LeftButton, pos=end)
            self.assertNotEqual(old, scene.yaw)
            self.assertIsNone(scene.drag_start)
            wheel = QtGui.QWheelEvent(QtCore.QPointF(60, 60), QtCore.QPointF(60, 60),
                                      QtCore.QPoint(), QtCore.QPoint(0, 120),
                                      QtCore.Qt.MouseButton.NoButton, QtCore.Qt.KeyboardModifier.NoModifier,
                                      QtCore.Qt.ScrollPhase.NoScrollPhase, False)
            self.app.sendEvent(scene, wheel)
            self.assertGreater(scene.zoom, 1)
            QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Minus)
            QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Up)
            QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Home)
            self.assertEqual(scene.zoom, 1)
            self.assertEqual(scene.yaw, scene.default_camera[0])
        first.show_settings()
        QtTest.QTest.mouseClick(first.settings_close, QtCore.Qt.MouseButton.LeftButton)
        first.activateWindow()
        first.play_button.setFocus()
        QtTest.QTest.keyClick(first.play_button, QtCore.Qt.Key.Key_Tab)
        self.assertIs(self.app.focusWidget(), first.restart_button)
        QtTest.QTest.keyClick(first.restart_button, QtCore.Qt.Key.Key_Return)
        self.assertEqual(first.timeline.position, 0)
        first.brain.clearFocus()
        first.robot.clearFocus()
        first.timeline.play(True)
        old = first.brain.yaw
        first.last_tick -= .1
        first.tick()
        self.assertGreater(first.brain.yaw, old)
        first.timeline.play(False)
        old = first.brain.yaw
        first.last_tick -= .1
        first.tick()
        self.assertEqual(first.brain.yaw, old)
        first.managed = True
        first.close()
        self.assertFalse(first.isVisible())
        self.assertFalse(first.timeline.playing)
        first.managed = False

    def test_import_loading_error_preservation_and_dialog(self):
        from PySide6 import QtCore, QtTest
        window = self.make_window()
        with tempfile.TemporaryDirectory(dir="/tmp/opencode") as directory:
            path = Path(directory) / "loaded.npz"
            spectrum = demo()
            np.savez(path, power_db=spectrum.db, frequencies=spectrum.frequencies, time_step=spectrum.step)
            with patch("nerve_gears.app.W.QFileDialog.getOpenFileName", return_value=(str(path), "")):
                QtTest.QTest.mouseClick(window.open_button, QtCore.Qt.MouseButton.LeftButton)
            self.assertTrue(window.busy)
            self.assertFalse(window.play_button.isEnabled())
            deadline = time.monotonic() + 5
            while window.busy and time.monotonic() < deadline:
                self.app.processEvents()
            self.assertFalse(window.busy)
            self.assertFalse(window.spectrum.synthetic)
            previous = window.spectrum
            window.open_path(Path(directory) / "missing.npz")
            deadline = time.monotonic() + 5
            while window.busy and time.monotonic() < deadline:
                self.app.processEvents()
            self.assertIs(window.spectrum, previous)
            self.assertIn("Не удалось", window.status.text())
            window.pool.waitForDone()

    def test_process_handshake_unicode_eof_and_bad_frame(self):
        entry = Path(__file__).resolve().parents[1] / "payload/main.py"
        for data, code in ((json.dumps({"type": "init", "protocol": 1, "instanceId": "пример", "parameters": {}}).encode() + b"\n", 0),
                           (b"[1,2,3]\n", 2), (b"x" * (1024 * 1024 + 1) + b"\n", 2)):
            process = subprocess.run([sys.executable, str(entry), "--qualia"], input=data,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20)
            self.assertEqual(process.returncode, code, process.stderr.decode())
            messages = [json.loads(line) for line in process.stdout.splitlines()]
            self.assertEqual(messages[0], {"type": "ready", "protocol": 1})
            if code == 0:
                self.assertEqual(messages[1]["type"], "state")

    def test_real_mesh_line_values_and_grid(self):
        import hashlib
        window = self.make_window()
        assets = Path(__file__).resolve().parents[1] / "payload/nerve_gears/assets"
        metadata = json.loads((assets / "brain-source.json").read_text())
        self.assertEqual(hashlib.sha256((assets / "brain.npz").read_bytes()).hexdigest(), metadata["assetSha256"])
        self.assertEqual(metadata["author"], "Anderson Winkler")
        self.assertEqual(metadata["license"], "CC-BY-SA-3.0")
        self.assertEqual(len(window.brain.triangles), 70000)
        self.assertTrue(np.isfinite(window.brain.triangles).all())
        self.assertTrue(window.robot.floor_grid)
        source = window.spectrum
        selected = source.db[:, (source.frequencies >= 8) & (source.frequencies < 30)]
        np.testing.assert_allclose(window.heat.values, 10 * np.log10(np.mean(10 ** (selected / 10), axis=1)))
        window.show()
        self.app.processEvents()
        self.assertGreater(window.brain.height(), 400)
        self.assertGreater(window.robot.height(), 600)
        self.assertFalse(window.status.isVisible())

    def test_raster_depth_interpolation_and_transparent_background(self):
        from nerve_gears.raster import Rasterizer
        raster = Rasterizer()
        xy = np.array([[(2., 2.), (18., 2.), (2., 18.)]] * 2)
        depth = np.array([[1., 1., 1.], [2., 2., 2.]])
        colors = np.array([[(220., 0., 0.)] * 3, [(0., 180., 0.)] * 3])
        for order in ([0, 1], [1, 0]):
            image = raster.render(xy[order], depth[order], colors[order], 24, 24)
            self.assertEqual(image.pixelColor(5, 5).getRgb(), (0, 180, 0, 255))
            self.assertEqual(image.pixelColor(23, 23).alpha(), 0)
        colors[1] = [(0., 0., 0.), (160., 0., 0.), (0., 160., 0.)]
        image = raster.render(xy, depth, colors, 24, 24)
        self.assertEqual(image.pixelColor(5, 5).getRgb(), (35, 35, 0, 255))


if __name__ == "__main__":
    unittest.main()
