"""Blender 5.3 source for the icon and the on-screen transmitter.
Model units are millimetres. Inlay.json contains the closed contours on
the front plate, in the same local coordinate system as the housing.
"""
import argparse
import json
import math
import sys
from pathlib import Path

import bpy
import bmesh
from mathutils import Vector

pi = math.pi
sin, cos = math.sin, math.cos
root=Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument("--output",type=Path,default=root/"build"/"Art")
parser.add_argument("--scene-only",action="store_true")
parser.add_argument("--mini2", action="store_true", help="Build the second-generation USB transmitter artwork")
args=parser.parse_args(sys.argv[sys.argv.index("--")+1:] if "--" in sys.argv else [])
args.output.mkdir(parents=True,exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.name = "Mic Mini · studio"
scene.unit_settings.system = "METRIC"
scene.unit_settings.scale_length = .001
scene.unit_settings.length_unit = "MILLIMETERS"
scene.render.engine = "CYCLES"
scene.cycles.samples = 12
scene.cycles.use_adaptive_sampling = True
scene.cycles.adaptive_threshold = .006
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 7
scene.cycles.diffuse_bounces = 3
scene.cycles.glossy_bounces = 5
scene.cycles.sample_clamp_indirect = 6
scene.render.resolution_x = scene.render.resolution_y = 1600
scene.render.resolution_percentage = 100
scene.render.film_transparent = True
scene.render.use_stamp = False
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = "RGBA"
scene.render.image_settings.color_depth = "16"
scene.render.filepath = "//frames/"
scene.view_settings.view_transform = "AgX"
scene.view_settings.look = "AgX - Medium High Contrast"
scene.view_settings.exposure = 0
scene.world = bpy.data.worlds.new("Studio surround")
scene.world.use_nodes = True
bg = scene.world.node_tree.nodes["Background"]
bg.inputs["Color"].default_value = (.49, .53, .61, 1)
bg.inputs["Strength"].default_value = .22


def group(name):
    collection = bpy.data.collections.new(name)
    scene.collection.children.link(collection)
    return collection


def shader(name, color, rough, metal=0, *, grain=0, strength=.12, coat=0,
           light=0, anisotropy=0, ior=1.46):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.diffuse_color = (*color, 1)
    graph = mat.node_tree
    surface = graph.nodes["Principled BSDF"]
    surface.inputs["Base Color"].default_value = (*color, 1)
    surface.inputs["Roughness"].default_value = rough
    surface.inputs["Metallic"].default_value = metal
    surface.inputs["IOR"].default_value = ior
    surface.inputs["Coat Weight"].default_value = coat
    surface.inputs["Coat Roughness"].default_value = .25
    surface.inputs["Anisotropic"].default_value = anisotropy
    if light:
        surface.inputs["Emission Color"].default_value = (*color, 1)
        surface.inputs["Emission Strength"].default_value = light
    if grain:
        coord = graph.nodes.new("ShaderNodeTexCoord")
        coord.location = (-1030, 20)
        noise = graph.nodes.new("ShaderNodeTexNoise")
        noise.location = (-780, 20)
        noise.inputs["Scale"].default_value = grain
        noise.inputs["Detail"].default_value = 2.5
        noise.inputs["Roughness"].default_value = .62
        graph.links.new(coord.outputs["Object"], noise.inputs["Vector"])
        bump = graph.nodes.new("ShaderNodeBump")
        bump.location = (-310, -230)
        bump.inputs["Strength"].default_value = strength
        bump.inputs["Distance"].default_value = .022
        graph.links.new(noise.outputs["Fac"], bump.inputs["Height"])
        graph.links.new(bump.outputs["Normal"], surface.inputs["Normal"])
        roughmap = graph.nodes.new("ShaderNodeMapRange")
        roughmap.location = (-310, 50)
        roughmap.inputs["To Min"].default_value = rough - .11
        roughmap.inputs["To Max"].default_value = rough + .11
        graph.links.new(noise.outputs["Fac"], roughmap.inputs["Value"])
        graph.links.new(roughmap.outputs["Result"], surface.inputs["Roughness"])
    return mat


housing = shader("Carbon · bead-blasted PC", (.034, .035, .0395), .395, grain=7.85, strength=.48, coat=.055)
cap = shader("Rear cover · graphite", (.022, .023, .028), .425, grain=9)
rubber = shader("Soft-touch key caps", (.043, .045, .053), .48, grain=11, strength=.2)
ink = shader("Warm white pad print", (.62, .649, .665), .48)
gasket = shader("Key wells · graphite elastomer", (.004, .004, .006), .62)
anodized = shader("Anodized black aluminium", (.052, .054, .063), .3, .75, grain=10)
grille = shader("Acoustic screen · gunmetal", (.108, .112, .126), .37, .7, grain=15, strength=.1)
foam = shader("Acoustic foam", (.003, .003, .004), .91, grain=11, strength=.58)
clip = shader("Spring clip · satin titanium", (.265, .277, .303), .315, .92, grain=13)
silver = shader("Milled silver", (.686, .756, .845), .16, .99, anisotropy=.33, coat=.09)
led = shader("Bluetooth · blue diffuser", (.002, .088, .748), .24, coat=.52, light=1.82)


def mesh(name, verts, faces, mat, smooth=True):
    data = bpy.data.meshes.new(name)
    data.from_pydata(verts, [], faces)
    data.update()
    ob = bpy.data.objects.new(name, data)
    collection.objects.link(ob)
    if mat:
        data.materials.append(mat)
    if smooth:
        data.polygons.foreach_set("use_smooth", [True] * len(data.polygons))
    return ob


def outline(w, h, radius, steps=18, edges=1):
    # CCW when viewed along the normal, with equal topology on every ring.
    r = min(w * .49999, h * .49999, radius)
    a, b = w/2-r, h/2-r
    points = []
    for i, (cx, cy) in enumerate([(a, b), (-a, b), (-a, -b), (a, -b)]):
        for j in range(steps + 1):
            t = (i + j / steps) * pi / 2
            points.append((cx + r * cos(t), cy + r * sin(t)))
        x0, y0 = points[-1]
        for k in range(1, edges):
            points.append((x0 - (2 * cx * k / edges if i % 2 == 0 else 0),
                           y0 - (2 * cy * k / edges if i % 2 else 0)))
    return points


def front(u, v, d):
    return u, -d, v


def left(u, v, d):
    return -d, -u, v


def top(u, v, d):
    return u, v, d


def rings(name, sections, mat, closed=False):
    n = len(sections[0])
    faces = []
    for j in range(len(sections) if closed else len(sections)-1):
        i, k = j * n, ((j+1) % len(sections)) * n
        for u in range(n):
            v = (u + 1) % n
            faces.append((i + u, i + v, k + v, k + u))
    if not closed:
        faces.append(tuple(reversed(range(n))))
        faces.append(tuple(range(k, k+n)))
    return mesh(name, [p for s in sections for p in s], faces, mat)


def plate(name, axes, loc, dims, radius, bevel, mat, steps=18):
    w, h, depth = dims
    u, v, center = loc
    r = min(bevel, depth*.499, radius*.95)
    layers = []
    for j in range(2):
        for i in range(7):
            angle = (-1 + j + i / 6) * pi/2
            delta = r * (1 - cos(angle))
            d = center + (depth/2-r) * (-1 + 2*j) + r*sin(angle)
            layers.append([axes(u+x, v+y, d) for x, y in outline(w-2*delta, h-2*delta, radius-delta, steps)])
    return rings(name, layers, mat)


def line(name, points, width, mat, cyclic=False):
    data = bpy.data.curves.new(name, "CURVE")
    data.dimensions = "3D"
    data.bevel_depth = width/2
    data.bevel_resolution = 5
    data.resolution_u = 12
    data.use_fill_caps = True
    spline = data.splines.new("POLY")
    spline.points.add(len(points)-1)
    for p, pos in zip(spline.points, points):
        p.co = (*pos, 1)
    spline.use_cyclic_u = cyclic
    ob = bpy.data.objects.new(name, data)
    collection.objects.link(ob)
    data.materials.append(mat)
    return ob

def cut(target, tool):
    bpy.context.view_layer.objects.active = target
    modifier = target.modifiers.new("Pocket", "BOOLEAN")
    modifier.object = tool
    modifier.operation = "DIFFERENCE"
    modifier.solver = "EXACT"
    bpy.ops.object.modifier_apply(modifier=modifier.name)
    bpy.data.objects.remove(tool, do_unlink=True)


def smooth_peak(x, y, r=.161):
    return max(x, y) + max(0., r - abs(x-y))**2 / (4*r)


def face_depth(x, z):
    if args.mini2:
        return 5.72 - .0006 * (x*x + z*z)
    # The two broad asymmetric facets meet just above the plate. Unlike a
    # normal map, these faces change both the profile and reflected light.
    brow = (z-6.05) * .237
    flank = (-x-4.6 + .44*(z-6.05)) * .172
    return 5.72 - .0011*x*x - .0014*z*z - smooth_peak(smooth_peak(0., brow), flank)


collection = group("01  ·  Enclosure")
layers = []
def section(inset, d, blend=0):
    corner = 6.24 if args.mini2 else 4.7
    loop = outline(26.55-2*inset, 26.06-2*inset, corner-inset, 32, 46)
    layers.append([front(x, z, d + blend*(face_depth(x, z)-5.72)) for x, z in loop])


for i in range(7):
    angle = (i/6-1) * pi/2
    section(.22 * (1 - cos(angle)), -4.03 + .22*sin(angle))
section(0., -1.8)
section(.012, .2)
section(.04, 1., .2)
section(.1, 2.41, .72)
for i in range(26):
    angle = i/25 * pi/2
    section(.15 + 2.64*(1-cos(angle)), 3.08 + 2.64*sin(angle), 1)
# A fine interior grid keeps the front facet intersections smooth.
rim = layers[-1]
for i in range(1, 98):
    f = 1-i/98
    layers.append([front(x*f, z*f, face_depth(x*f, z*f)) for x, _, z in rim])
body = rings("Carbon housing · asymmetric crown", layers, housing)
plate("Parting seam", front, (0, 0, -4.278), (26.28, 25.79, .19), 6.13 if args.mini2 else 4.57, .062, gasket)
plate("Rear housing", front, (0, 0, -4.895), (26.425, 25.935, 1.155), 6.2 if args.mini2 else 4.65, .52, cap)
if args.mini2:
    # The detachable magnetic front sits above a fine shadow line. Use
    # rounded, separate solids so the reveal is visible at grazing angles.
    glass = shader("Obsidian magnetic cover", (.043, .049, .061), .34, .12, grain=14, strength=.17, coat=.14)
    plate("Magnet seam", front, (0, 0, 5.46), (25.22, 24.76, .92), 5.7, .43, gasket)
    plate("Cover lip", front, (0, 0, 5.78), (25.15, 24.69, .92), 5.65, .43, anodized)
    plate("Front cover", front, (0, 0, 6.02), (24.97, 24.51, 1.64), 5.57, .813, glass)

collection = group("02  ·  Clothing clip")
plate("Rear cushion", front, (0, 0, -5.53), (16.7, 23.3, .58), 4.1, .28, rubber)
for side in (-1, 1):
    plate("Hinge support", left, (-6.3, 2.95, side*6.8), (3.9, 5.04, 1.12), 1.46, .23, cap)
    plate("Steel knuckle", left, (-7.38, 2.95, side*7.44), (3.6, 3.3, .8), 1.63, .21, clip)
    plate("Pivot pin", left, (-7.38, 2.95, side*7.87), (1.75, 1.75, .32), .874, .12, anodized)
plate("Hinge axle", left, (-7.38, 2.95, 0), (1.21, 1.21, 15.9), .604, .16, clip)
spring = [(2.56*t-1.28, 7.38+1.04*math.cos(t*14*pi), 2.95+1.04*math.sin(t*14*pi)) for t in (i/300 for i in range(301))]
line("Wound spring", spring, .34, anodized)
back = plate("Bent steel clip", front, (0, 0, -8.94), (18.4, 25.35, 1.06), 3.55, .47, clip)
for pt in back.data.vertices:
    pt.co.y += .05*pt.co.z + .013*max(pt.co.z-6, 0)**2
plate("Spring pad", front, (0, -7., -7.), (14.9, 3.3, 2.67), 1.4, .91, rubber)

collection = group("03  ·  Controls")
u = -1.25
for name, z, height in [("Pair", 3.59, 7.4), ("Power", -5.4, 5.23)]:
    plate(name+" recess", left, (u, z, 13.241), (3.44, height, .31), 1.7, .141, gasket)
    plate(name+" boundary", left, (u, z, 13.357), (3.17, height-.33, .37), 1.56, .175, anodized)
    plate(name+" key", left, (u, z, 13.486), (2.98, height-.58, .48), 1.48, .21, rubber)
cut(body, plate("Window", left, (u, 10.14, 13.), (3.59, 1.49, 2.05), .74, .138, None))
plate("Diffuser recess", left, (u, 10.14, 12.44), (3.62, 1.55, .84), .765, .18, gasket)
plate("Status LED", left, (u, 10.14, 12.86), (3.31, 1.16, .395), .579, .193, led)
plate("Secondary diffuser", left, (u, 10.27, -13.04), (3.31, 1.16, .36), .575, .174, ink)


def print_line(name, coords, w):
    line(name, [left(u+x, z, 13.683) for x, z in coords], w, ink)
    for x, z in [coords[0], coords[-1]]:
        plate("Rounded ink end", left, (u+x, z, 13.683), (w, w, w), w/2, w/2, ink, 7)


arc = [(.974*cos(t), -5.41+.974*sin(t)) for t in (.30*pi-i*1.6*pi/48 for i in range(49))]
print_line("Standby", arc, .346)
print_line("Switch", [(0, -4.35), (0, -5.34)], .355)
for direction in [1,-1]:
    coords = [(-.735, .46)]
    coords += [(-.735*cos(i*pi/30),1.5+.735*sin(i*pi/30)) for i in range(31)]
    coords += [(.735, .74)]
    coords += [(.1+.635*cos(i*pi/30),.74-.635*sin(i*pi/30)) for i in range(1,16)]
    coords += [(-.105, .022), (-.30,-.072)]
    print_line("Link", [(direction*x, 3.59+direction*z) for x,z in coords], .37)

collection = group("04  ·  Acoustic screen")
cut(body, plate("Port", top, (0, .12, 13.02), (13.86, 3.97, 1.31), 1.965, .19, None))
plate("Foam under grille", top, (0, .12, 12.81), (13.68, 3.77, .19), 1.87, .087, foam)
border = [(13.82, 3.93, 12.95), (13.82, 3.93, 13.065), (13.64, 3.75, 13.055),
          (13.19, 3.30, 13.11), (13.09, 3.20, 12.98), (13.09, 3.20, 12.89)]
rings("Recessed grille lip", [[top(x, y+.12, height) for x,y in outline(w,h,h/2,48)]
                              for w,h,height in border], anodized, True)
# Each perforation has an actual open centre and bevelled wall. The foam
# under the metal remains visible at steep angles.
verts, faces = [], []
pitch = .432
for j in range(-4,5):
    for i in range(-16,17):
        x, y = (i + .5*(j%2))*pitch, j*pitch*math.sqrt(3)/2
        if math.hypot(max(0.,abs(x)-4.94),y) > 1.493:
            continue
        base = len(verts)
        count = 24
        for layer in range(4):
            for k in range(count):
                t = k*2*pi/count
                radius = [pitch*.502 / cos((t+pi/6)%(pi/3)-pi/6), .168, .149, .146][layer]
                h = [12.982, 13.102, 12.95, 12.91][layer]
                verts.append((x+radius*cos(t), y+.12+radius*sin(t), h))
        for layer in range(3):
            for k in range(count):
                a = base + layer*count + k
                b = base + layer*count + (k+1)%count
                faces.append((a,b,b+count,a+count))
mesh("Perforated steel grille", verts, faces, grille, False)

holder = group("05  ·  Inlaid plate")
collection = group("06  ·  Studio")


def point(ob, target):
    ob.rotation_euler = (Vector(target)-ob.location).to_track_quat("-Z","Y").to_euler()


def area(name, loc, size, watts, color=(1., 1., 1.), target=(0,0,0), roll=0):
    lamp = bpy.data.lights.new(name, "AREA")
    lamp.shape = "RECTANGLE"
    lamp.size, lamp.size_y = size
    lamp.energy = watts
    lamp.color = color
    ob = bpy.data.objects.new(name, lamp)
    collection.objects.link(ob)
    ob.location = loc
    point(ob, target)
    ob.rotation_euler.rotate_axis("Z", math.radians(roll))
    return ob


area("Softbox · key", (-38, -32, 53), (55, 26), 27000, (1., .967, .929), roll=28)
area("Large overhead silk", (4, 8, 62), (66, 38), 18600, (.84,.915,1.))
area("Rear kicker · left", (-33, 18, 14), (9, 41), 9200, (.78,.867,1.))
area("Fine right rim", (42, 16, 17), (12, 58), 17600, (.9,.945,1.))
area("Face softbox", (38,-59,22), (27, 40), 12500, (.915,.964,1.))
area("Silver strip", (34, -54, -19), (42, 3.5), 1690, (1.,.96,.91), roll=-14)
area("Lower reflection strip", (39,-57,-35), (55,6), 1840, (.84,.91,1.), roll=-14)
area("Low bounce", (-15,-30,-48), (66,42), 4250, (.787,.886,1.))
cam = bpy.data.cameras.new("Studio lens")
camera = bpy.data.objects.new("Camera · installation icon", cam)
collection.objects.link(camera)
scene.camera = camera
cam.type = "PERSP"
cam.lens = 148
cam.clip_start = .1
cam.clip_end = 600
target = Vector((-.35, .77, -.24))
camera.location = target + Vector((-.67, -1., .475)).normalized() * (194)
point(camera, target)
# Lens diffusion uses only the real emission pass. Highlights on the metal
# stay crisp. The point spread scales with the output resolution.
scene.view_layers[0].use_pass_emit = True
comp = bpy.data.node_groups.new("Emitter bloom", "CompositorNodeTree")
scene.compositing_node_group = comp
comp.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
result = comp.nodes.new("NodeGroupOutput")
result.location = (720, 300)
source = comp.nodes.new("CompositorNodeRLayers")
source.location = (-700, 250)
image = source.outputs["Image"]
for index, (spread, weight) in enumerate([(.027, .19), (.069, .165)]):
    blur = comp.nodes.new("CompositorNodeBlur")
    blur.inputs["Type"].default_value="Fast Gaussian"
    blur.location = (-320, -160-index*270)
    blur.inputs["Size"].default_value = (1030*spread, 1030*spread)
    comp.links.new(source.outputs["Emission"], blur.inputs["Image"])
    mix = comp.nodes.new("ShaderNodeMix")
    mix.location = (-72+index*230, 300)
    mix.data_type = "RGBA"
    mix.blend_type = "ADD"
    mix.clamp_result = False
    mix.inputs[0].default_value = weight
    comp.links.new(image, mix.inputs[6])
    comp.links.new(blur.outputs[0], mix.inputs[7])
    image = mix.outputs[2]
alpha = comp.nodes.new("CompositorNodeSetAlpha")
alpha.location = (435, 300)
comp.links.new(image, alpha.inputs["Image"])
comp.links.new(source.outputs["Alpha"], alpha.inputs["Alpha"])
comp.links.new(alpha.outputs["Image"], result.inputs["Image"])

from math import radians
S = bpy.context.scene
S.name = "A single button · product plates"
S.render.fps = 30
S.render.resolution_x = 1600
S.render.resolution_y = int(1600 * 9 / 16)
S.render.resolution_percentage = 100
S.render.use_persistent_data = True
S.render.image_settings.color_depth = "8"
S.render.image_settings.compression = 20
S.render.film_transparent = True
S.render.use_motion_blur = True
S.render.motion_blur_shutter = .44
S.render.use_stamp = False
S.frame_start = 1
S.frame_end = 1
S.cycles.samples = 12
S.cycles.preview_samples = 16
S.cycles.use_adaptive_sampling = False
S.cycles.adaptive_threshold = .035
S.cycles.seed = 19
S.cycles.use_animated_seed = False
S.cycles.max_bounces = 3
S.cycles.diffuse_bounces = 2
S.cycles.glossy_bounces = 2
S.cycles.use_denoising = True
S.cycles.denoiser = "OPENIMAGEDENOISE"
S.cycles.denoising_quality = "FAST"
S.cycles.denoising_prefilter = "NONE"
S.cycles.device = "CPU" if args.mini2 else "GPU"
if not args.scene_only and not args.mini2:
    prefs = bpy.context.preferences.addons["cycles"].preferences
    import os
    supported=[]
    for backend in (["CUDA"] if os.environ.get("CYCLES_CUDA_ONLY") else ["OPTIX","CUDA","METAL"]):
        try:
            supported = [d.name for d in prefs.get_devices_for_type(backend) if d.type==backend]
        except (TypeError,RuntimeError):
            continue
        if not supported: continue
        prefs.compute_device_type=backend
        for d in prefs.devices:
            d.use = d.type==backend
        print("ACCELERATOR",backend,supported,flush=True)
        break
    else:
        raise RuntimeError("No GPU Cycles backend available")
S.cycles.use_auto_tile=False
S.cycles.tile_size=4096
S.cycles.denoising_use_gpu=not args.mini2
S.render.compositor_device="CPU"
S.render.threads_mode="FIXED"
S.render.threads=8 if args.mini2 else 2

obs = bpy.data.objects
cam = S.camera
cam.data.lens = 102
cam.data.clip_start = .05
cam.data.clip_end = 800
cam.data.dof.use_dof = True
cam.data.dof.aperture_blades = 9
cam.data.dof.aperture_ratio = 1.12
cam.rotation_mode = "QUATERNION"
loops = json.loads((root / "Artwork" / "Inlay.json").read_text())
surface = bpy.data.curves.new("Pressed insignia","CURVE")
surface.dimensions = "2D"
surface.fill_mode = "BOTH"
surface.resolution_u = 3
surface.extrude = .105
surface.bevel_depth = .014
surface.bevel_resolution = 3
surface.twist_smooth = 4
for ring in loops:
    s=surface.splines.new("POLY")
    s.points.add(len(ring)-1)
    s.use_cyclic_u=True
    for p,(x,y) in zip(s.points,ring):
        p.co=(x,y,0,1)
plate=bpy.data.objects.new("Original face plate",surface)
holder.objects.link(plate)
plate.rotation_euler.x=pi/2
plate.location=(0.,-5.776,.12)
mat = bpy.data.materials["Milled silver"]
mat.name = "Brushed stainless steel"
bs = mat.node_tree.nodes["Principled BSDF"]
bs.inputs["Base Color"].default_value=(.67,.666,.656,1)
bs.inputs["Roughness"].default_value=.26
bs.inputs["Anisotropic"].default_value=.305
bs.inputs["Metallic"].default_value=.88
surface.materials.append(mat)
for m in list(bpy.data.materials):
    if not m.users:bpy.data.materials.remove(m)
button=[o for o in obs if o.name in ["Pair boundary","Pair key"] or o.name.startswith("Link") or
        (o.name.startswith("Rounded ink end") and int(o.name.split(".")[-1] if "." in o.name else "0")>=4)]
# Satin anisotropic grain running across the machined plate.
nodes=mat.node_tree.nodes
links=mat.node_tree.links
tc=nodes.new("ShaderNodeTexCoord")
mp=nodes.new("ShaderNodeVectorMath")
mp.operation="MULTIPLY"
mp.inputs[1].default_value=(.22,18.,1.)
grain=nodes.new("ShaderNodeTexNoise")
grain.inputs["Scale"].default_value=3.
grain.inputs["Detail"].default_value=2.1
bump=nodes.new("ShaderNodeBump")
bump.inputs["Strength"].default_value=.1
bump.inputs["Distance"].default_value=.0018
rough=nodes.new("ShaderNodeMapRange")
rough.inputs["To Min"].default_value=.13
rough.inputs["To Max"].default_value=.29
for item,x,y in [(tc,-1110,100),(mp,-910,100),(grain,-730,100),(bump,-440,0),(rough,-440,260)]:
    item.location=(x,y)
links.new(tc.outputs["Object"],mp.inputs[0])
links.new(mp.outputs[0],grain.inputs["Vector"])
links.new(grain.outputs["Fac"],bump.inputs["Height"])
links.new(bump.outputs["Normal"],bs.inputs["Normal"])
links.new(grain.outputs["Fac"],rough.inputs[0])
links.new(rough.outputs[0],bs.inputs["Roughness"])
# The long strip gives a reflected band of light, even in close-up.
st=bpy.data.lights.new("Moving strip","AREA")
st.shape="RECTANGLE"
st.size=4.6
st.size_y=38
st.color=(.965,.984,1.)
st.energy=1120.
st.diffuse_factor=0.
sb=bpy.data.objects.new("Moving strip",st)
holder.objects.link(sb)
sb.location=(-22,-42,-4)
sb.visible_diffuse=False
# Printed ink sits flush to the key. Scale across the key's normal only.
for o in obs:
    if o.name.startswith(("Link","Standby","Switch","Rounded ink end")):
        o.scale.x=.105
        o.location.x=-13.721+13.683*o.scale.x
base_button=[(o,o.location.x) for o in button]
if args.mini2:
    # Match the user manual's front view. Mirror the actual control assembly
    # including the LED aperture, leaving the engraved logo right-reading.
    for ob in [body, *bpy.data.collections["03  ·  Controls"].objects]:
        ob.scale.x *= -1
        ob.location.x *= -1
    plate.location.y = -6.847
    plate.scale = (1.12, 1.12, .4)
    plate.location.z = 0
    bs.inputs["Base Color"].default_value=(.37,.40,.44,1)
    bs.inputs["Metallic"].default_value=.64
    for ob in obs:
        if ob.type == "LIGHT":
            ob.location.x *= -1
lamps = {o.name:o for o in obs if o.type=="LIGHT"}
base_light={k:(v.location.copy(),v.data.energy) for k,v in lamps.items()}
power_node=led.node_tree.nodes["Principled BSDF"]
power_node.inputs["Base Color"].default_value=(.002,.088,.748,1.)
power_node.inputs["Emission Color"].default_value=(.0018,.18,1.,1.)
status=power_node.inputs["Emission Strength"]
world=S.world.node_tree.nodes["Background"].inputs["Strength"]
for o in obs:
    if o.type=="LIGHT":o.rotation_mode="QUATERNION"

def at(obj, target):
    obj.rotation_quaternion = (Vector(target)-obj.location).to_track_quat("-Z","Y")
S.render.resolution_x=1600
S.render.resolution_y=1280
S.render.fps=30
S.render.image_settings.compression=15
S.render.use_motion_blur=False
S.render.filepath="//hero/"
S.name="The pairing button"
S.cycles.samples=12
S.cycles.seed=3
cam.data.dof.use_dof=True
cam.data.dof.aperture_fstop=1.3
cam.data.lens=103.
cam.data.shift_x=-.026
cam.data.shift_y=.006
obs["Pair recess"].location.x=.08
TARGET = -32.20576
if args.mini2:
    TARGET *= -1
    power_node.inputs["Base Color"].default_value=(.003,.58,.115,1.)
    power_node.inputs["Emission Color"].default_value=(.005,1.,.18,1.)


def resting_pose(t=1., press=0.):
    ang = TARGET * t
    angle=radians(ang);pitch=radians(15.4*t)
    cam.data.shift_x=(.026 if args.mini2 else -.026)*t
    cam.data.shift_y=.006*t
    span=48.
    focus=(0.,.28,.57*t)
    distance=span*cam.data.lens/36.
    cam.location=Vector(focus)+distance*Vector((sin(angle)*cos(pitch),-cos(angle)*cos(pitch),sin(pitch)))
    at(cam,focus)
    cam.data.dof.focus_distance=distance-8.4
    for ob,anchor in base_button:
        ob.location.x=(anchor-.144+.512*press) * (-1 if args.mini2 else 1)
    status.default_value=1.82
    world.default_value=.165
    for name,lamp in lamps.items():
        pos,power=base_light[name]
        lamp.location=pos.copy()
        lamp.data.energy=power*{"Softbox · key":.95,"Large overhead silk":.86,"Fine right rim":1.75,"Rear kicker · left":1.16,"Face softbox":1.24,"Silver strip":1.44,"Lower reflection strip":1.46,"Low bounce":.52}.get(name,1.)
        if name=="Moving strip":
            lamp.location=(-37*sin(angle)*cos(pitch)+4,-5.8-37*cos(angle)*cos(pitch),-37*sin(pitch))
        if name=="Softbox · key":lamp.location.x+= -7. if args.mini2 else 7.
        at(lamp,(0,0,0))


resting_pose()
bpy.context.view_layer.update()
bpy.context.preferences.filepaths.save_version = 0
S.render.filepath = "//Transmitter.png"
bpy.ops.wm.save_as_mainfile(filepath=str(args.output.resolve() / "Transmitter.blend"))
if not args.scene_only:
    bpy.ops.render.render(write_still=True)
    if args.mini2:
        # Render a short light field, not a video. At runtime Metal projects
        # adjacent samples onto this exact low-poly copy of the solids.
        import struct
        output = root / "Resources" / "Mini2" / "Practice"
        output.mkdir(parents=True, exist_ok=True)
        packed = bytearray()
        for ob in list(obs):
            if ob.type != "MESH" or ob.name.startswith(("Rounded ink", "Perforated")):
                continue
            # Keep the silhouette, seams, and moving button as separate parts.
            # The fine grille and printing are already in the light maps.
            limit = 3000 if ob == body else 1100 if ob.name == "Front cover" else 240
            mod = ob.modifiers.new("App mesh", "DECIMATE")
            mod.ratio = min(1., limit / max(1, len(ob.data.loop_triangles)))
            evaluated = ob.evaluated_get(bpy.context.evaluated_depsgraph_get())
            geo = evaluated.to_mesh()
            geo.calc_loop_triangles()
            for tri in geo.loop_triangles:
                for idx in tri.vertices:
                    point3 = ob.matrix_world @ geo.vertices[idx].co
                    packed.extend(struct.pack("<hhhh", *(round(v*32767/24) for v in point3), int(ob in button)))
            evaluated.to_mesh_clear()
            ob.modifiers.remove(mod)
        assert 0 < len(packed) <= 512 * 1024, len(packed)
        (output / "Transmitter.mesh").write_bytes(packed)
        S.render.resolution_x = 600
        S.render.resolution_y = 480
        cam.data.dof.use_dof = False
        S.cycles.samples = 8
        for frame in [35, 36, 0, 8, 12, 15, 18, 21, 24, 27]:
            x = min(1., frame / 35.)
            resting_pose(x**3 * (10 - 15*x + 6*x*x), float(frame == 36))
            label = {35:"Rest", 36:"Down"}.get(frame, "Turn" + str(frame))
            S.render.filepath = str(output / (label + ".png"))
            bpy.ops.render.render(write_still=True)
