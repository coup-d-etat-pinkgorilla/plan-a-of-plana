"""Interpolation and matrices in the Flutter player's (a,b,x,c,d,y) order."""
from bisect import bisect_right
from functools import lru_cache
from math import atan2, cos, degrees, hypot, radians, sin

from .skeleton import FormatError


def cubic(a, b, c, d, u):
    v = 1 - u
    return v*v*v*a + 3*v*v*u*b + 3*v*u*u*c + u*u*u*d


def sample(track, t):
    i = bisect_right(track.times, t) - 1
    if i < 0:
        return None
    first = track.values[i]
    if i + 1 == len(track.times) or not track.curves or t == track.times[i]:
        return first
    curve = track.curves[i]
    if curve == 1:
        return first
    start, end = track.times[i:i+2]
    last = track.values[i+1]
    if curve == 0:
        u = (t - start) / (end - start)
        return tuple(a + (b-a)*u for a, b in zip(first, last))
    result = []
    for a, (x1, y1, x2, y2), b in zip(first, curve, last):
        low, high = 0., 1.
        for _ in range(40):
            u = (low + high) * .5
            if cubic(start, x1, x2, end, u) < t:
                low = u
            else:
                high = u
        result.append(cubic(a, y1, y2, b, (low+high)*.5))
    return tuple(result)


def local_matrix(setup):
    rotation, x, y, sx, sy, shear_x, shear_y, _ = setup
    rx, ry = radians(rotation + shear_x), radians(rotation + 90 + shear_y)
    return sx*cos(rx), sy*cos(ry), x, sx*sin(rx), sy*sin(ry), y


def multiply(parent, child):
    a,b,x,c,d,y = parent
    e,f,u,g,h,v = child
    return a*e+b*g, a*f+b*h, a*u+b*v+x, c*e+d*g, c*f+d*h, c*u+d*v+y


def layer_sampler(skeleton):
    @lru_cache(maxsize=640)
    def sampled(name, time):
        return [(track, sample(track, time)) for track in skeleton.animations[name]
                if time >= track.times[0]]
    return sampled


def local_pose(skeleton, layers, sampled=None):
    if sampled is None:
        sampled = layer_sampler(skeleton)
    locals_ = [list(b.setup) for b in skeleton.bones]
    slots = [(s["setup_attachment"], s["color"]) for s in skeleton.slots]
    for name, time in layers:
        for track, value in sampled(name, time):
            i = track.index
            if track.group == "slot":
                att, rgba = slots[i]
                slots[i] = (value, rgba) if track.kind == 0 else (att, value)
            else:
                start = {0: 0, 1: 1, 4: 3, 7: 5}[track.kind]
                for j, offset in enumerate(value, start):
                    setup = skeleton.bones[i].setup[j]
                    locals_[i][j] = setup * offset if track.kind == 4 else setup + offset
    return locals_, slots


def inherited(parent, setup, mode):
    local = local_matrix(setup)
    ordinary = multiply(parent, local)
    if mode == 0:
        return ordinary
    a, b, _, c, d, _ = parent
    det = a*d - b*c
    if mode == 2:
        # Axial stretches in the orientation of the parent's first axis.
        length = hypot(a, c)
        if length < 1e-12:
            raise FormatError("singular inheritance basis")
        ex, ey = a/length, c/length
        normal_scale = abs(det) / length
        xx = length*ex*ex + normal_scale*ey*ey
        xy = (length-normal_scale)*ex*ey
        yy = length*ey*ey + normal_scale*ex*ex
        basis = xx, xy, 0, xy, yy, 0
        axes = multiply(basis, local)
    elif mode == 3:
        angle = radians(setup[0])
        dx = a*cos(angle) + b*sin(angle)
        dy = c*cos(angle) + d*sin(angle)
        length = hypot(dx, dy)
        if length < 1e-12:
            raise FormatError("singular inheritance direction")
        ex, ey = dx/length, dy/length
        sign = -1 if det < 0 else 1
        basis = ex, -sign*ey, 0, ey, sign*ex, 0
        axes = multiply(basis, local_matrix((0, *setup[1:])))
    else:
        raise FormatError("unsupported inheritance")
    return axes[0], axes[1], ordinary[2], axes[3], axes[4], ordinary[5]


def world_pose(skeleton, layers, sampled=None):
    locals_, slots = local_pose(skeleton, layers, sampled)
    parents = [b.parent for b in skeleton.bones]
    world = [None] * len(parents)
    children = [[] for _ in parents]
    for i, p in enumerate(parents):
        if p is not None:
            children[p].append(i)

    def evaluate(i):
        p = parents[i]
        world[i] = (local_matrix(locals_[i]) if p is None else
                    inherited(world[p], locals_[i], skeleton.bones[i].inherit))

    for i in range(len(world)):
        evaluate(i)
    for constraint in skeleton.constraints:
        i = constraint.bone
        target = world[constraint.target]
        a,b,x,c,d,y = world[i]
        if constraint.mixes:
            ox, oy = constraint.offsets[1:3]
            tx = target[0]*ox + target[1]*oy + target[2]
            ty = target[3]*ox + target[4]*oy + target[5]
            mx, my = constraint.mixes
            world[i] = a,b,x+mx*(tx-x),c,d,y+my*(ty-y)
        else:
            setup = list(locals_[i])
            p = parents[i]
            if p is None or skeleton.bones[i].inherit or setup[7] <= 0 or setup[3] <= 0:
                raise FormatError("unsupported IK basis")
            pa,pb,_,pc,pd,_ = world[p]
            determinant = pa*pd-pb*pc
            if abs(determinant) < 1e-12:
                raise FormatError("singular IK parent")
            dx,dy = target[2]-x, target[5]-y
            lx,ly = (pd*dx-pb*dy)/determinant, (pa*dy-pc*dx)/determinant
            setup[0] = degrees(atan2(ly,lx)) - setup[5]
            setup[3] = hypot(lx,ly)/setup[7]
            world[i] = multiply(world[p], local_matrix(setup))
        pending = list(children[i])
        while pending:
            child = pending.pop()
            evaluate(child)
            pending.extend(children[child])
    return world, slots
