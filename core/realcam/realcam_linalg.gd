class_name RealCamLinalg
extends RefCounted

## Small dense linear algebra for the real camera solver (F-052 slice 4,
## plans/REAL_CAMERA_MATCH_PLAN.md §1.7). PURE and static, float64 throughout.
##
## Matrices are PackedFloat64Array in ROW-MAJOR order: A[i * n + j]. The solver's
## systems are at most 13 x 13, so plain O(n^3) loops are the right tool.
## A rotation is 9 floats, row-major, mapping WORLD directions to CAMERA
## directions (the plan's signature said Basis; Basis is float32, so the
## solver never carries one).

const JACOBI_MAX_SWEEPS := 100


## Solve A x = b for symmetric positive definite A. Empty on a failed
## factorisation (a pivot <= 0 or not finite).
static func cholesky_solve(a: PackedFloat64Array, n: int, b: PackedFloat64Array) -> PackedFloat64Array:
	var l := cholesky(a, n)
	if l.is_empty():
		return PackedFloat64Array()
	return _cholesky_back(l, n, b)


## The lower factor L (row-major, A = L Lᵀ), or empty.
static func cholesky(a: PackedFloat64Array, n: int) -> PackedFloat64Array:
	if a.size() < n * n or n <= 0:
		return PackedFloat64Array()
	var l := PackedFloat64Array()
	l.resize(n * n)
	l.fill(0.0)
	for i in n:
		for j in i + 1:
			var s := a[i * n + j]
			for k in j:
				s -= l[i * n + k] * l[j * n + k]
			if i == j:
				if not (s > 0.0) or not is_finite(s):
					return PackedFloat64Array()
				l[i * n + i] = sqrt(s)
			else:
				l[i * n + j] = s / l[j * n + j]
	return l


static func _cholesky_back(l: PackedFloat64Array, n: int, b: PackedFloat64Array) -> PackedFloat64Array:
	var y := PackedFloat64Array()
	y.resize(n)
	for i in n:
		var s := b[i]
		for k in i:
			s -= l[i * n + k] * y[k]
		y[i] = s / l[i * n + i]
	var x := PackedFloat64Array()
	x.resize(n)
	for ii in n:
		var i := n - 1 - ii
		var s := y[i]
		for k in range(i + 1, n):
			s -= l[k * n + i] * x[k]
		x[i] = s / l[i * n + i]
	return x


## Solve A x = b by Gaussian elimination with partial pivoting (any square A).
## Empty when A is singular to working precision.
static func gauss_solve(a: PackedFloat64Array, n: int, b: PackedFloat64Array) -> PackedFloat64Array:
	if a.size() < n * n or b.size() < n or n <= 0:
		return PackedFloat64Array()
	var m := a.duplicate()
	var x := b.duplicate()
	var scale := 0.0
	for v in m:
		scale = maxf(scale, absf(v))
	if scale <= 0.0:
		return PackedFloat64Array()
	for c in n:
		var piv := c
		for r in range(c + 1, n):
			if absf(m[r * n + c]) > absf(m[piv * n + c]):
				piv = r
		if absf(m[piv * n + c]) <= scale * 1.0e-15:
			return PackedFloat64Array()
		if piv != c:
			for j in n:
				var t := m[c * n + j]
				m[c * n + j] = m[piv * n + j]
				m[piv * n + j] = t
			var tb := x[c]
			x[c] = x[piv]
			x[piv] = tb
		var d := m[c * n + c]
		for r in range(c + 1, n):
			var f := m[r * n + c] / d
			if f == 0.0:
				continue
			for j in range(c, n):
				m[r * n + j] -= f * m[c * n + j]
			x[r] -= f * x[c]
	for ii in n:
		var i := n - 1 - ii
		var s := x[i]
		for j in range(i + 1, n):
			s -= m[i * n + j] * x[j]
		x[i] = s / m[i * n + i]
	for v in x:
		if not is_finite(v):
			return PackedFloat64Array()
	return x


## The inverse of a symmetric positive definite matrix (via Cholesky), or empty.
static func invert_spd(a: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var l := cholesky(a, n)
	if l.is_empty():
		return PackedFloat64Array()
	var inv := PackedFloat64Array()
	inv.resize(n * n)
	var e := PackedFloat64Array()
	e.resize(n)
	for c in n:
		e.fill(0.0)
		e[c] = 1.0
		var col := _cholesky_back(l, n, e)
		for r in n:
			inv[r * n + c] = col[r]
	return inv


## Eigen-decomposition of a symmetric matrix by cyclic Jacobi rotations.
## {values: PackedFloat64Array (descending), vectors: PackedFloat64Array (row-major,
## COLUMN k is the unit eigenvector of values[k])}.
static func jacobi_eigen_sym(a: PackedFloat64Array, n: int) -> Dictionary:
	var m := a.duplicate()
	var v := PackedFloat64Array()
	v.resize(n * n)
	v.fill(0.0)
	for i in n:
		v[i * n + i] = 1.0
	var norm := 0.0
	for x in m:
		norm += x * x
	for _sweep in JACOBI_MAX_SWEEPS:
		var off := 0.0
		for p in n:
			for q in range(p + 1, n):
				off += m[p * n + q] * m[p * n + q]
		if off <= norm * 1.0e-32 or off == 0.0:
			break
		for p in n:
			for q in range(p + 1, n):
				var apq := m[p * n + q]
				if apq == 0.0:
					continue
				var app := m[p * n + p]
				var aqq := m[q * n + q]
				var theta := (aqq - app) / (2.0 * apq)
				var t := (1.0 if theta >= 0.0 else -1.0) / (absf(theta) + sqrt(theta * theta + 1.0))
				var c := 1.0 / sqrt(t * t + 1.0)
				var s := t * c
				for k in n:
					var mkp := m[k * n + p]
					var mkq := m[k * n + q]
					m[k * n + p] = c * mkp - s * mkq
					m[k * n + q] = s * mkp + c * mkq
				for k in n:
					var mpk := m[p * n + k]
					var mqk := m[q * n + k]
					m[p * n + k] = c * mpk - s * mqk
					m[q * n + k] = s * mpk + c * mqk
				for k in n:
					var vkp := v[k * n + p]
					var vkq := v[k * n + q]
					v[k * n + p] = c * vkp - s * vkq
					v[k * n + q] = s * vkp + c * vkq
	# Sort descending (selection sort; n <= 13).
	var vals := PackedFloat64Array()
	vals.resize(n)
	for i in n:
		vals[i] = m[i * n + i]
	var order: Array = []
	for i in n:
		order.append(i)
	for i in n:
		var best := i
		for j in range(i + 1, n):
			if vals[order[j]] > vals[order[best]]:
				best = j
		var t2 = order[i]
		order[i] = order[best]
		order[best] = t2
	var out_vals := PackedFloat64Array()
	out_vals.resize(n)
	var out_vecs := PackedFloat64Array()
	out_vecs.resize(n * n)
	for k in n:
		var src: int = order[k]
		out_vals[k] = vals[src]
		for r in n:
			out_vecs[r * n + k] = v[r * n + src]
	return {"values": out_vals, "vectors": out_vecs}


## Condition number estimate: largest over smallest eigenvalue, after the
## Jacobi (diagonal) scaling D^-1/2 A D^-1/2 when `scaled`. INF when the
## smallest is <= 0 or a diagonal entry is not positive.
static func cond_estimate(a: PackedFloat64Array, n: int, scaled: bool = true) -> float:
	var m := scale_sym(a, n) if scaled else a
	if m.is_empty():
		return INF
	var ev: PackedFloat64Array = jacobi_eigen_sym(m, n)["values"]
	var hi := ev[0]
	var lo := ev[n - 1]
	if not (lo > 0.0) or not is_finite(hi):
		return INF
	return hi / lo


## D^-1/2 A D^-1/2 with D = diag(A) (unit diagonal). Empty if a diagonal is <= 0.
static func scale_sym(a: PackedFloat64Array, n: int) -> PackedFloat64Array:
	var s := PackedFloat64Array()
	s.resize(n)
	for i in n:
		var d := a[i * n + i]
		if not (d > 0.0):
			return PackedFloat64Array()
		s[i] = 1.0 / sqrt(d)
	var m := PackedFloat64Array()
	m.resize(n * n)
	for i in n:
		for j in n:
			m[i * n + j] = a[i * n + j] * s[i] * s[j]
	return m


## Horn's closed-form rotation (quaternion method): the R that best maps unit
## `world_dirs` onto unit `cam_dirs` (cam ≈ R · world) in the weighted least-
## squares sense. Inputs are flat PackedFloat64Array (3 per direction); weights
## may be empty (all 1). Returns 9 floats, row-major, or empty when there is
## nothing to fit.
static func horn_rotation(world_dirs: PackedFloat64Array, cam_dirs: PackedFloat64Array,
		weights: PackedFloat64Array = PackedFloat64Array()) -> PackedFloat64Array:
	var m := mini(world_dirs.size(), cam_dirs.size()) / 3
	if m < 2:
		return PackedFloat64Array()
	var s := PackedFloat64Array()
	s.resize(9)
	s.fill(0.0)
	for i in m:
		var w := weights[i] if i < weights.size() else 1.0
		for a in 3:
			for b in 3:
				s[a * 3 + b] += w * world_dirs[i * 3 + a] * cam_dirs[i * 3 + b]
	var sxx := s[0]
	var sxy := s[1]
	var sxz := s[2]
	var syx := s[3]
	var syy := s[4]
	var syz := s[5]
	var szx := s[6]
	var szy := s[7]
	var szz := s[8]
	var nmat := PackedFloat64Array([
		sxx + syy + szz, syz - szy, szx - sxz, sxy - syx,
		syz - szy, sxx - syy - szz, sxy + syx, szx + sxz,
		szx - sxz, sxy + syx, -sxx + syy - szz, syz + szy,
		sxy - syx, szx + sxz, syz + szy, -sxx - syy + szz])
	var eig := jacobi_eigen_sym(nmat, 4)
	var vec: PackedFloat64Array = eig["vectors"]
	var qw := vec[0]
	var qx := vec[4]
	var qy := vec[8]
	var qz := vec[12]
	var qn := sqrt(qw * qw + qx * qx + qy * qy + qz * qz)
	if qn <= 0.0:
		return PackedFloat64Array()
	return quat_to_mat(qw / qn, qx / qn, qy / qn, qz / qn)


## Unit quaternion (w, x, y, z) -> 9 floats row-major.
static func quat_to_mat(w: float, x: float, y: float, z: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		1.0 - 2.0 * (y * y + z * z), 2.0 * (x * y - w * z), 2.0 * (x * z + w * y),
		2.0 * (x * y + w * z), 1.0 - 2.0 * (x * x + z * z), 2.0 * (y * z - w * x),
		2.0 * (x * z - w * y), 2.0 * (y * z + w * x), 1.0 - 2.0 * (x * x + y * y)])


# -- 3 x 3 helpers (row-major, 9 floats) ----------------------------------------------

static func mat3_mul(a: PackedFloat64Array, b: PackedFloat64Array) -> PackedFloat64Array:
	var o := PackedFloat64Array()
	o.resize(9)
	for i in 3:
		for j in 3:
			o[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j]
	return o


static func mat3_transpose(a: PackedFloat64Array) -> PackedFloat64Array:
	return PackedFloat64Array([a[0], a[3], a[6], a[1], a[4], a[7], a[2], a[5], a[8]])


## R · (x, y, z).
static func mat3_apply(a: PackedFloat64Array, x: float, y: float, z: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		a[0] * x + a[1] * y + a[2] * z,
		a[3] * x + a[4] * y + a[5] * z,
		a[6] * x + a[7] * y + a[8] * z])


## Rᵀ · (x, y, z).
static func mat3_apply_t(a: PackedFloat64Array, x: float, y: float, z: float) -> PackedFloat64Array:
	return PackedFloat64Array([
		a[0] * x + a[3] * y + a[6] * z,
		a[1] * x + a[4] * y + a[7] * z,
		a[2] * x + a[5] * y + a[8] * z])


## exp([w]x): the rotation by the rotation vector w (Rodrigues).
static func rot_exp(wx: float, wy: float, wz: float) -> PackedFloat64Array:
	var t := sqrt(wx * wx + wy * wy + wz * wz)
	if t < 1.0e-12:
		return PackedFloat64Array([1.0, -wz, wy, wz, 1.0, -wx, -wy, wx, 1.0])
	var kx := wx / t
	var ky := wy / t
	var kz := wz / t
	var s := sin(t)
	var c1 := 1.0 - cos(t)
	return PackedFloat64Array([
		1.0 + c1 * (-ky * ky - kz * kz), -s * kz + c1 * kx * ky, s * ky + c1 * kx * kz,
		s * kz + c1 * kx * ky, 1.0 + c1 * (-kx * kx - kz * kz), -s * kx + c1 * ky * kz,
		-s * ky + c1 * kx * kz, s * kx + c1 * ky * kz, 1.0 + c1 * (-kx * kx - ky * ky)])


## The angle (rad) of the rotation taking a to b.
static func rot_angle_between(a: PackedFloat64Array, b: PackedFloat64Array) -> float:
	var m := mat3_mul(mat3_transpose(a), b)
	var tr := m[0] + m[4] + m[8]
	# acos loses precision near 0; use the skew part as well.
	var sx := m[7] - m[5]
	var sy := m[2] - m[6]
	var sz := m[3] - m[1]
	return atan2(0.5 * sqrt(sx * sx + sy * sy + sz * sz), 0.5 * (tr - 1.0))
