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


# Preview pigments only. These are not Apple colour standards.
MATTE_FINISHES = (
    ("black", (0.110, 0.110, 0.118), (0.086, 0.086, 0.090), (0.72, 0.72, 0.74)),
    ("silver", (0.780, 0.780, 0.800), (0.620, 0.620, 0.640), (0.22, 0.22, 0.24)),
    ("glacier", (0.745, 0.820, 0.847), (0.580, 0.670, 0.710), (0.18, 0.24, 0.28)),
    ("burgundy", (0.420, 0.188, 0.251), (0.310, 0.125, 0.176), (0.86, 0.78, 0.80)),
    ("night-sky", (0.106, 0.141, 0.188), (0.078, 0.106, 0.145), (0.74, 0.78, 0.84)),
    ("star-white", (0.910, 0.894, 0.863), (0.760, 0.745, 0.710), (0.28, 0.26, 0.24)),
)


def actor_from_shape(
    shape: cq.Shape,
    color: tuple[float, float, float],
    specular: float = 0.18,
    specular_power: float = 24,
) -> vtk.vtkActor:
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
    actor.GetProperty().SetSpecular(specular)
    actor.GetProperty().SetSpecularPower(specular_power)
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

    for slug, body_color, pad_color, mark_color in MATTE_FINISHES:
        finish_actors = [
            actor_from_shape(builder.enclosure().val(), body_color, specular=0.04, specular_power=8),
            actor_from_shape(builder.ring_insert().val(), (0.980, 0.522, 0.078), specular=0.08, specular_power=10),
            actor_from_shape(builder.mark_preview().val(), mark_color, specular=0.02, specular_power=6),
            actor_from_shape(builder.mic_markers().val(), pad_color, specular=0.04, specular_power=8),
        ]
        render(
            f"matte-{slug}.png",
            finish_actors,
            (118, -132, 78),
            (0, 0, 1),
            (0, 0, 10),
            zoom=1.05,
        )


if __name__ == "__main__":
    main()
