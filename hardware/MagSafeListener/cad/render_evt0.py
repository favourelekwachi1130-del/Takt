#!/usr/bin/env python3
"""Render preview images of the EVT-0 enclosure. Not a factory deliverable."""

from __future__ import annotations

import importlib.util
from pathlib import Path

import cadquery as cq
import vtk

HERE = Path(__file__).resolve().parent
PREVIEWS = HERE / "previews"


def load_builder():
    spec = importlib.util.spec_from_file_location("build_evt0", HERE / "build_evt0.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def actor_from_shape(shape: cq.Shape, color: tuple[float, float, float]) -> vtk.vtkActor:
    vertices, triangles = shape.tessellate(0.15)
    points = vtk.vtkPoints()
    for vertex in vertices:
        points.InsertNextPoint(vertex.x, vertex.y, vertex.z)
    cells = vtk.vtkCellArray()
    for tri in triangles:
        cells.InsertNextCell(3)
        for index in tri:
            cells.InsertCellPoint(index)
    poly = vtk.vtkPolyData()
    poly.SetPoints(points)
    poly.SetPolys(cells)
    normals = vtk.vtkPolyDataNormals()
    normals.SetInputData(poly)
    normals.SetFeatureAngle(40)
    normals.Update()
    mapper = vtk.vtkPolyDataMapper()
    mapper.SetInputConnection(normals.GetOutputPort())
    actor = vtk.vtkActor()
    actor.SetMapper(mapper)
    actor.GetProperty().SetColor(*color)
    actor.GetProperty().SetSpecular(0.18)
    actor.GetProperty().SetSpecularPower(24)
    return actor


def render(name: str, actors: list[vtk.vtkActor], position, view_up, focal, zoom: float = 0.82) -> None:
    renderer = vtk.vtkRenderer()
    renderer.SetBackground(0.965, 0.965, 0.955)
    for actor in actors:
        renderer.AddActor(actor)
    light = vtk.vtkLight()
    light.SetPosition(70, -110, 90)
    light.SetFocalPoint(0, 0, 12)
    light.SetIntensity(1.05)
    renderer.AddLight(light)
    fill = vtk.vtkLight()
    fill.SetPosition(-80, 40, 50)
    fill.SetIntensity(0.55)
    renderer.AddLight(fill)
    rim = vtk.vtkLight()
    rim.SetPosition(0, -40, 30)
    rim.SetIntensity(0.35)
    renderer.AddLight(rim)
    camera = renderer.GetActiveCamera()
    camera.SetPosition(*position)
    camera.SetFocalPoint(*focal)
    camera.SetViewUp(*view_up)
    renderer.ResetCamera()
    camera.Zoom(zoom)
    renderer.ResetCameraClippingRange()
    window = vtk.vtkRenderWindow()
    window.SetOffScreenRendering(1)
    window.AddRenderer(renderer)
    window.SetSize(1400, 1000)
    window.Render()
    grab = vtk.vtkWindowToImageFilter()
    grab.SetInput(window)
    grab.Update()
    writer = vtk.vtkPNGWriter()
    path = PREVIEWS / name
    writer.SetFileName(str(path))
    writer.SetInputConnection(grab.GetOutputPort())
    writer.Write()
    print(f"wrote {path.name}")


def main() -> None:
    builder = load_builder()
    PREVIEWS.mkdir(exist_ok=True)
    body = actor_from_shape(builder.enclosure().val(), (0.227, 0.227, 0.235))
    ring = actor_from_shape(builder.ring_insert().val(), (0.980, 0.522, 0.078))
    mark = actor_from_shape(builder.mark_preview().val(), (0.145, 0.145, 0.150))
    ports = actor_from_shape(builder.mic_markers().val(), (0.78, 0.78, 0.80))
    actors = [body, ring, mark, ports]
    render("iso.png", actors, (118, -132, 78), (0, 0, 1), (0, 0, 10), zoom=1.05)
    render("top.png", actors, (0, 0, 190), (0, 1, 0), (0, 0, 12), zoom=0.92)
    render("rear.png", actors, (0, -170, 18), (0, 0, 1), (0, 0, 10), zoom=1.20)


if __name__ == "__main__":
    main()
