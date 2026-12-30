import os
import sys
import unittest

import numpy as np

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "payload"))

from PySide6 import QtCore, QtGui, QtTest, QtWidgets as W
from main import Protocol, Scene, Window
from myo_lift.raster import Rasterizer
from myo_lift.scene import BALL_TRAVEL, DEFAULT_CAMERA


class MyoLiftTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = W.QApplication.instance() or W.QApplication([])

    def test_ball_lift_is_proportional_and_bounded(self):
        scene = Scene()
        scene.set_strength(.25)
        self.assertAlmostEqual(scene.strength, .25)
        scene.set_strength(2.)
        self.assertEqual(scene.strength, 1.)
        scene.set_strength(-1.)
        self.assertEqual(scene.strength, 0.)

    def test_scene_has_supports_cylinder_and_ball_mesh(self):
        scene = Scene()
        self.assertGreater(len(scene.static_triangles), 200)
        self.assertGreater(len(scene.ball.triangles), 400)
        self.assertTrue(scene.static_triangles[:, :, 1].min() < 0)
        self.assertTrue(scene.static_triangles[:, :, 1].max() > 2.8)

    def test_no_input_means_no_lift(self):
        window = Window(False)
        self.addCleanup(window.close)
        self.assertEqual(window.scene.strength, 0.)
        window.accept_strength(.6)
        self.assertAlmostEqual(window.scene.strength, .6)
        self.assertIn("0.60", window.state.text())

    def test_invalid_input_does_not_move_ball(self):
        window = Window(False)
        self.addCleanup(window.close)
        window.accept_strength(.4)
        window.accept_strength("not-a-number")
        self.assertAlmostEqual(window.scene.strength, .4)
        self.assertIn("Отклонён", window.state.text())

    def test_small_input_changes_are_not_discarded(self):
        scene = Scene()
        scene.set_strength(.001)
        self.assertEqual(scene.strength, .001)

    def test_glass_is_transparent_and_edge_reflective(self):
        scene = Scene()
        mesh = scene.glass[0]
        rotation = scene.rotation()
        transformed = (mesh.triangles-(0,1.51,0)) @ rotation.T
        rgba = scene.attributes(mesh, transformed, rotation)
        self.assertLess(rgba[..., 3].max(), .5)
        self.assertLess(rgba[..., 3].min(), .04)
        self.assertGreater(np.ptp(rgba[..., 3]), .25)

    def test_ball_stays_inside_tube_at_both_limits(self):
        scene = Scene()
        ball = scene.ball.triangles
        self.assertGreater(ball[..., 1].min(), .30)
        self.assertLess(ball[..., 1].max()+BALL_TRAVEL, 2.74)
        self.assertLess(np.linalg.norm(ball[..., (0, 2)], axis=-1).max(), .525)

    def test_default_camera_fits_entire_apparatus(self):
        scene = Scene()
        triangles = np.concatenate([mesh.triangles for mesh in scene.parts[1:]])
        transformed = (triangles-(0,1.51,0)) @ scene.rotation().T
        for width, height in ((328, 350), (968, 740), (1800, 950), (700, 1000)):
            with self.subTest(size=(width, height)):
                projected = scene.project(transformed, width, height)
                self.assertGreater(projected[..., 0].min(), 12)
                self.assertLess(projected[..., 0].max(), width-12)
                self.assertGreater(projected[..., 1].min(), 36)
                self.assertLess(projected[..., 1].max(), height-20)

    def test_ball_visible_through_glass_at_all_signal_levels(self):
        scene = Scene()
        for strength in (0., .5, 1.):
            scene.set_strength(strength)
            scene.render_image(650, 700)
            pixels = scene.raster.pixels[..., :3].astype(float)
            copper = (pixels[..., 0] > pixels[..., 1]*1.15) & (pixels[..., 1] > pixels[..., 2]*1.15)
            self.assertGreater(copper.sum(), 1000)

    def test_scene_stays_visible_below_the_grid_plane(self):
        scene = Scene()
        for pitch in (.16, 0., -.2, -.45, -.65):
            with self.subTest(pitch=pitch):
                scene.pitch = pitch
                scene.render_image(650, 700)
                pixels = scene.raster.pixels[..., :3].astype(float)
                # The apparatus must survive a dip under the ground plane even
                # though the grid and the ground shadows fade out entirely.
                # From underneath the ball sits against the key light, so check
                # for the rendered apparatus instead of bright copper pixels.
                self.assertGreater(np.abs(pixels-36).sum(axis=-1).__gt__(24).sum(), 5000)
                copper = (pixels[..., 0] > pixels[..., 1]*1.15) & (pixels[..., 1] > pixels[..., 2]*1.15)
                self.assertGreater(copper.sum(), 80)

    def test_camera_keyboard_mouse_wheel_and_reset(self):
        scene = Scene()
        scene.resize(640, 680)
        scene.show()
        self.addCleanup(scene.close)
        QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Right)
        self.assertNotEqual(scene.yaw, DEFAULT_CAMERA[0])
        QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Up)
        self.assertNotEqual(scene.pitch, DEFAULT_CAMERA[1])
        QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Plus)
        self.assertGreater(scene.zoom, 1)
        QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Minus)
        self.assertAlmostEqual(scene.zoom, 1)
        QtTest.QTest.mousePress(scene, QtCore.Qt.MouseButton.LeftButton, pos=QtCore.QPoint(100,100))
        QtTest.QTest.mouseMove(scene, QtCore.QPoint(140,120))
        QtTest.QTest.mouseRelease(scene, QtCore.Qt.MouseButton.LeftButton, pos=QtCore.QPoint(140,120))
        self.assertIsNone(scene.drag)
        self.assertGreater(scene.yaw, DEFAULT_CAMERA[0]+.12)
        wheel = QtGui.QWheelEvent(QtCore.QPointF(200,200), QtCore.QPointF(200,200),
                                  QtCore.QPoint(), QtCore.QPoint(0,120),
                                  QtCore.Qt.MouseButton.NoButton, QtCore.Qt.KeyboardModifier.NoModifier,
                                  QtCore.Qt.ScrollPhase.NoScrollPhase, False)
        W.QApplication.sendEvent(scene, wheel)
        self.assertGreater(scene.zoom, 1)
        QtTest.QTest.keyClick(scene, QtCore.Qt.Key.Key_Home)
        self.assertEqual((scene.yaw, scene.pitch, scene.zoom), DEFAULT_CAMERA)

    def test_host_window_action_and_input(self):
        window = Window(False)
        self.addCleanup(window.close)
        protocol = Protocol(window)
        protocol.handle({"type":"event", "id":"show_window"})
        self.assertTrue(window.isVisible())
        protocol.handle({"type":"input", "port":"strength", "value":.75})
        self.assertEqual(window.scene.strength, .75)


class RasterizerTests(unittest.TestCase):
    def setUp(self):
        self.raster = Rasterizer()
        self.xy = np.array([[[1,1], [7,1], [1,7]]], float)
        self.depth = np.zeros((1,3))

    def test_per_vertex_color_layout(self):
        colors = np.tile((200., 80., 40., 1.), (1,3,1))
        self.raster.render(self.xy, self.depth, colors, 8, 8)
        np.testing.assert_array_equal(self.raster.pixels[2,2], (200,80,40,255))

    def test_invalid_color_shape_rejected_before_native_call(self):
        with self.assertRaises(ValueError):
            self.raster.render(self.xy, self.depth, np.array([[200.,80.,40.]]), 8, 8)

    def test_alpha_blends_instead_of_hiding_ball(self):
        xy = np.repeat(self.xy, 2, axis=0)
        depth = np.array([[0.,0.,0.], [1.,1.,1.]])
        colors = np.array([[[200.,80.,40.,1.]]*3, [[100.,200.,220.,.25]]*3])
        self.raster.render(xy, depth, colors, 8, 8, opaque_count=1)
        np.testing.assert_array_equal(self.raster.pixels[2,2], (175,110,85,255))

    def test_glass_behind_opaque_geometry_is_hidden(self):
        xy = np.repeat(self.xy, 2, axis=0)
        depth = np.array([[1.,1.,1.], [0.,0.,0.]])
        colors = np.array([[[200.,80.,40.,1.]]*3, [[100.,200.,220.,.25]]*3])
        self.raster.render(xy, depth, colors, 8, 8, opaque_count=1)
        np.testing.assert_array_equal(self.raster.pixels[2,2], (200,80,40,255))

    def test_shared_glass_edge_blends_only_once(self):
        xy = np.array([[[1,1], [7,1], [1,7]], [[7,1], [7,7], [1,7]]], float)
        colors = np.tile((100.,200.,220.,.5), (2,3,1))
        self.raster.render(xy, np.zeros((2,3)), colors, 8, 8, opaque_count=0)
        np.testing.assert_array_equal(self.raster.pixels[1:7,1:7,:3],
                                      np.tile((68,118,128), (6,6,1)))


if __name__ == "__main__":
    unittest.main()
