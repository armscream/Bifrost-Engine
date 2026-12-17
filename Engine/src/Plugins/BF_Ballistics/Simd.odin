// BF_Ballistics/Simd.odin
//
// SoA velocity integration kernel for projectile steps. One call integrates
// gravity, wind and drag for up to a vector width of same-profile projectiles;
// scalar fallback matches the per-projectile path exactly.

package BF_Ballistics

import "core:simd"

import mth "../../Core/BF_Math"

@(private)
ballistics_integrate_one_scalar :: proc(
	v: mth.Vec3,
	dt: f32,
	gravity: mth.Vec3,
	gravity_scale: f32,
	use_gravity, use_drag, use_wind, use_bc: bool,
	wind: mth.Vec3,
	wind_response: f32,
	cross_section, mass, bc: f32,
) -> mth.Vec3 {
	out := v
	if use_gravity {
		g := ballistics_vec3_scale(gravity, gravity_scale)
		out = ballistics_vec3_add(out, ballistics_vec3_scale(g, dt))
	}
	if !use_drag && !use_wind do return out
	rel := out
	if use_wind {
		w := ballistics_vec3_scale(wind, wind_response)
		rel = ballistics_vec3_add(rel, ballistics_vec3_scale(w, -1))
	}
	if use_drag {
		vmag := mth.vec3_len(rel)
		if vmag > 1e-4 {
			cd_a := cross_section / max(mass, f32(1e-4))
			if use_bc do cd_a /= max(bc, f32(0.01))
			k := 0.5 * 1.225 * cd_a * vmag
			accel := ballistics_vec3_scale(rel, -k)
			out = ballistics_vec3_add(out, ballistics_vec3_scale(accel, dt))
		}
	} else if use_wind {
		target := ballistics_vec3_scale(wind, wind_response)
		delta := ballistics_vec3_add(target, ballistics_vec3_scale(out, -1))
		blend := min(dt * 0.5, f32(1))
		out = ballistics_vec3_add(out, ballistics_vec3_scale(delta, blend))
	}
	return out
}

@(private)
ballistics_integrate_scalar :: proc(
	vx, vy, vz: [^]f32,
	count: int,
	dt: f32,
	gravity: mth.Vec3,
	gravity_scale: f32,
	use_gravity, use_drag, use_wind, use_bc: bool,
	wind: mth.Vec3,
	wind_response: f32,
	cross_section, mass, bc: f32,
) {
	for i in 0 ..< count {
		v := ballistics_integrate_one_scalar(
			{vx[i], vy[i], vz[i]}, dt, gravity, gravity_scale,
			use_gravity, use_drag, use_wind, use_bc,
			wind, wind_response, cross_section, mass, bc,
		)
		vx[i] = v[0]
		vy[i] = v[1]
		vz[i] = v[2]
	}
}

@(private)
ballistics_broadcast8 :: #force_inline proc(v: f32) -> simd.f32x8 {
	return simd.f32x8{v, v, v, v, v, v, v, v}
}

@(private)
ballistics_load8 :: #force_inline proc(ptr: [^]f32) -> simd.f32x8 {
	return simd.from_array((cast(^[8]f32)ptr)^)
}

@(private)
ballistics_store8 :: #force_inline proc(ptr: [^]f32, v: simd.f32x8) {
	(cast(^[8]f32)ptr)^ = simd.to_array(v)
}

@(private)
ballistics_integrate_simd :: proc(
	vx, vy, vz: [^]f32,
	count: int,
	dt: f32,
	gravity: mth.Vec3,
	gravity_scale: f32,
	use_gravity, use_drag, use_wind, use_bc: bool,
	wind: mth.Vec3,
	wind_response: f32,
	cross_section, mass, bc: f32,
) {
	dt_v := ballistics_broadcast8(dt)
	gx := ballistics_broadcast8(gravity.x * gravity_scale * dt)
	gy := ballistics_broadcast8(gravity.y * gravity_scale * dt)
	gz := ballistics_broadcast8(gravity.z * gravity_scale * dt)
	wind_x := wind.x * wind_response
	wind_y := wind.y * wind_response
	wind_z := wind.z * wind_response
	wx := ballistics_broadcast8(wind_x)
	wy := ballistics_broadcast8(wind_y)
	wz := ballistics_broadcast8(wind_z)
	zero := ballistics_broadcast8(0)
	blend_scale := ballistics_broadcast8(min(dt * 0.5, f32(1)))
	cd_a := cross_section / max(mass, f32(1e-4))
	if use_bc do cd_a /= max(bc, f32(0.01))
	k_scale := ballistics_broadcast8(0.5 * 1.225 * cd_a)
	epsilon := ballistics_broadcast8(1e-4)

	i := 0
	for ; i + 8 <= count; i += 8 {
		fx := ballistics_load8(vx[i:])
		fy := ballistics_load8(vy[i:])
		fz := ballistics_load8(vz[i:])
		if use_gravity {
			fx += gx
			fy += gy
			fz += gz
		}
		if use_drag || use_wind {
			rx := fx
			ry := fy
			rz := fz
			if use_wind {
				rx -= wx
				ry -= wy
				rz -= wz
			}
			if use_drag {
				vmag := simd.sqrt(rx * rx + ry * ry + rz * rz)
				mask := simd.lanes_gt(vmag, epsilon)
				k := vmag * k_scale
				// Apply the threshold mask per lane so below-threshold lanes keep
				// the scalar helper's early-out behaviour.
				ax := simd.select(mask, rx * -k, zero)
				ay := simd.select(mask, ry * -k, zero)
				az := simd.select(mask, rz * -k, zero)
				fx += ax * dt_v
				fy += ay * dt_v
				fz += az * dt_v
			} else if use_wind {
				fx += (wx - fx) * blend_scale
				fy += (wy - fy) * blend_scale
				fz += (wz - fz) * blend_scale
			}
		}
		ballistics_store8(vx[i:], fx)
		ballistics_store8(vy[i:], fy)
		ballistics_store8(vz[i:], fz)
	}
	if i < count {
		ballistics_integrate_scalar(
			vx[i:], vy[i:], vz[i:], count - i, dt, gravity, gravity_scale,
			use_gravity, use_drag, use_wind, use_bc,
			wind, wind_response, cross_section, mass, bc,
		)
	}
}

ballistics_integrate_velocities :: proc(
	vx, vy, vz: [^]f32,
	count: int,
	dt: f32,
	gravity: mth.Vec3,
	gravity_scale: f32,
	use_gravity, use_drag, use_wind, use_bc: bool,
	wind: mth.Vec3,
	wind_response: f32,
	cross_section, mass, bc: f32,
	use_simd := true,
) {
	if count <= 0 do return
	if use_simd {
		ballistics_integrate_simd(
			vx, vy, vz, count, dt, gravity, gravity_scale,
			use_gravity, use_drag, use_wind, use_bc,
			wind, wind_response, cross_section, mass, bc,
		)
	} else {
		ballistics_integrate_scalar(
			vx, vy, vz, count, dt, gravity, gravity_scale,
			use_gravity, use_drag, use_wind, use_bc,
			wind, wind_response, cross_section, mass, bc,
		)
	}
}
