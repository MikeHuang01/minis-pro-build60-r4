# Recording workload for numpy's _multiarray_umath (numpy 2.x, no external deps).
# Broad but bounded: array creation/dtype casts, unary+binary ufuncs, reductions,
# shape/broadcast/join/split/pad, indexing/gather/scatter, sorting/searching,
# einsum/linalg/fft/polynomial, random, datetime/string/structured dtypes, IO.
import io
import os
import tempfile
import warnings

import numpy as np

warnings.filterwarnings("ignore")
rng = np.random.default_rng(20261221)
out = []


def ok(x):
    a = np.asarray(x)
    try:
        out.append(int(a.sum()) if a.size < 1000 else int(a.flat[0]))
    except Exception:
        out.append(int(a.size))


# ---- creation + dtypes / casts ----
for dt in ("?", "i1", "u1", "i2", "u2", "i4", "u4", "i8", "u8", "f2", "f4", "f8", "c8", "c16"):
    a = np.arange(1, 200, dtype=dt) if dt not in ("?", "f2", "c8", "c16") else np.arange(1, 200).astype(dt)
    ok(a.astype("f8").sum())
    ok(np.array([1, 2, 3], dtype=dt))
    ok(a.reshape(1, -1)[:, ::3])
for s, sub, rep in (("S8", b"a", b"Z"), ("U8", "a", "Z")):
    a = np.array([b"alpha", b"beta", b"gamma", b"delta"] if s == "S8" else ["alpha", "beta", "gamma", "delta"], dtype=s)
    ok(a == a[0])
    ok(np.char.str_len(a))
    ok(np.char.upper(a))
    ok(np.char.find(a, sub))
    ok(np.char.startswith(a, sub[:1]))
    ok(np.char.replace(a, sub, rep))
    ok(np.char.add(a, a))
    ok(np.char.multiply(a, 2))
    ok(np.char.encode(np.char.decode(a)) if s == "S8" else np.char.decode(np.char.encode(a)))
st = np.zeros(100, dtype=[("x", "i4"), ("y", "f8"), ("z", "U3")])
st["x"] = np.arange(100)
st["y"] = rng.normal(size=100)
st["z"] = rng.choice(["aa", "bb", "cc"], 100)
ok(np.sort(st, order="y"))
ok(np.argsort(st, order=("z", "x")))
ok(np.unique(st["z"], return_counts=True)[1])

a = rng.normal(size=(60, 80))
b = rng.integers(-1000, 1000, size=(80, 40))
ok(np.zeros((40, 50)))
ok(np.ones(300, dtype="f4") * 3.5)
ok(np.full((30, 30), 7.25))
ok(np.empty((20, 20)))
ok(np.empty_like(a))
ok(np.zeros_like(b))
ok(np.full_like(b, 3))
ok(np.arange(10000).reshape(100, 100)[::2, 1::3])
ok(np.arange(0.0, 1.0, 0.001)[:500])
ok(np.linspace(-5, 5, 4001))
ok(np.logspace(-3, 3, 1001))
ok(np.geomspace(1, 1024, 500))
ok(np.eye(120))
ok(np.identity(90, dtype="f4"))
ok(np.diag(np.arange(100.0), k=1))
ok(np.diag(np.eye(60), k=-2))
ok(np.tri(60))
ok(np.tril(np.arange(900).reshape(30, 30)))
ok(np.triu(np.arange(900).reshape(30, 30), 2))
ok(np.vander(np.linspace(-2, 2, 200), 12))
ok(np.fromfunction(lambda i, j: i * 10 + j, (50, 40), dtype=int))
ok(np.fromiter((i * i for i in range(1000)), dtype="i8", count=1000))
ok(np.meshgrid(np.arange(30), np.arange(20), indexing="ij")[0])
ok(np.indices((25, 30, 4)))
ok(np.mgrid[-2:2:30j, -1:3:20j])
ok(np.frombuffer(bytes(range(256)) * 4, dtype="u1").reshape(16, 64))
bb = np.arange(200, dtype="<u2").tobytes()
ok(np.frombuffer(bb, dtype="<u2", count=100, offset=20))
ok(np.fromstring("1,2,3,4,5,6,7,8", sep=",") if hasattr(np, "fromstring") else [1])

# ---- ufuncs: unary / binary / reduce / accumulate / outer ----
x = np.linspace(0.01, 20, 20001)
y = rng.normal(size=5000).astype("f4") * 3
ints = np.arange(-2000, 2000, dtype="i4")
fl = np.linspace(-10, 10, 10001)
for uf in (np.sin, np.cos, np.tan, np.arcsin, np.arccos, np.arctan, np.sinh, np.cosh, np.tanh,
           np.arcsinh, np.arccosh, np.arctanh, np.exp, np.exp2, np.expm1, np.log, np.log2,
           np.log10, np.log1p, np.sqrt, np.cbrt, np.square, np.reciprocal, np.absolute, np.fabs,
           np.sign, np.floor, np.ceil, np.trunc, np.rint, np.conjugate, np.real, np.imag,
           np.angle, np.deg2rad, np.rad2deg, np.negative, np.positive, np.isfinite, np.isnan,
           np.isinf, np.logical_not, np.spacing, np.nan_to_num):
    try:
        ok(uf(fl if uf not in (np.arccos, np.arccosh, np.arcsin, np.arctanh, np.sqrt, np.log, np.log2, np.log10, np.log1p, np.cbrt, np.reciprocal) else fl / 7.0 + 1.0001)[:1000])
    except Exception:
        pass
for uf in (np.bitwise_not, np.invert, np.signbit):
    ok(uf(ints))
for uf in (np.positive, np.negative, np.absolute, np.sign, np.square):
    ok(uf(ints))
for uf in (np.floor_divide, np.remainder):
    ok(uf(ints, 7))
for uf in (np.add, np.subtract, np.multiply, np.divide, np.true_divide, np.power, np.float_power,
           np.mod, np.remainder, np.fmod, np.arctan2, np.hypot, np.copysign, np.maximum,
           np.minimum, np.fmax, np.fmin, np.logaddexp, np.logaddexp2, np.nextafter):
    ok(uf(y, y[::-1] + 1.5))
for uf in (np.equal, np.not_equal, np.less, np.less_equal, np.greater, np.greater_equal,
           np.logical_and, np.logical_or, np.logical_xor):
    ok(uf(y, 0.0))
for uf in (np.bitwise_and, np.bitwise_or, np.bitwise_xor, np.left_shift, np.right_shift):
    ok(uf(ints, 5 if uf in (np.left_shift, np.right_shift) else ints[::-1]))
ok(np.divmod(ints, 9))
ok(np.modf(y))
ok(np.frexp(y))
ok(np.ldexp(y, np.arange(len(y))))
ok(np.heaviside(fl, 0.5))
ok(np.add.reduce(y)); ok(np.add.accumulate(y)); ok(np.add.outer(y[:50], y[:40]))
ok(np.multiply.reduce(y)); ok(np.logical_and.reduce(y > -100)); ok(np.maximum.reduce(y))
ok(np.bitwise_or.reduce(ints))
ok(np.add.reduceat(y, np.arange(0, len(y), 250)))
ok(np.add.outer(np.arange(20), np.arange(15)))

# ---- reductions / statistics ----
m = rng.normal(size=(300, 200))
m[rng.integers(0, 300, 100), rng.integers(0, 200, 100)] = np.nan
for red in (np.sum, np.prod, np.min, np.max, np.mean, np.std, np.var, np.ptp, np.any, np.all,
            np.nansum, np.nanmin, np.nanmax, np.nanmean, np.nanstd, np.nanvar, np.nanmedian,
            np.argmin, np.argmax, np.nanargmin, np.nanargmax):
    try:
        ok(red(m) if red not in (np.any, np.all) else red(m > 0.5))
        ok(red(m, axis=0)[:20])
        ok(red(m, axis=1)[:20])
    except Exception:
        pass
for f in (np.cumsum, np.cumprod, np.nancumsum, np.nancumprod):
    ok(f(m[:10, :50])[0])
ok(np.diff(m[0])); ok(np.gradient(m[:20, :20])[0]); ok(np.ediff1d(m[0]))
ok(np.percentile(m, [1, 5, 25, 50, 75, 95, 99]))
ok(np.quantile(m, np.linspace(0, 1, 21), axis=1)[:, :5])
ok(np.median(m, axis=0))
ok(np.average(m[0], weights=np.arange(1, 201), returned=True)[0])
ok(np.histogram(m[np.isfinite(m)], bins=80, range=(-4, 4))[0])
d2 = rng.normal(size=(4000, 2)); ok(np.histogram2d(d2[:, 0], d2[:, 1], bins=20)[0])
ok(np.histogramdd(rng.normal(size=(4000, 3)), bins=(5, 6, 7))[0])
ok(np.bincount(rng.integers(0, 50, 10000), minlength=60))
ok(np.digitize(y[:500], np.linspace(-2, 2, 21)))
ok(np.corrcoef(m[:8])); ok(np.cov(m[:8]))
ok(np.ptp(m[0])); ok(np.isclose(y[:100], y[:100] + 1e-12, atol=1e-8)); ok(np.allclose(y[:100], y[:100]))
ok(np.nonzero(y[:100] > 1.0)[0]); ok(np.flatnonzero(y[:100] > 1.0)); ok(np.argwhere(m[:20] > 1.5)[:5])
ok(np.where(y[:100] > 0, y[:100], -y[:100])); ok(np.searchsorted(np.sort(y[:200]), y[:50]))

# ---- shape / broadcasting / join / split / pad ----
ok(a.reshape(80, 60).T)
ok(a.ravel()); ok(a.flatten(order="F")[:500]); ok(np.transpose(a[:3, :4]))
ok(np.swapaxes(a[:3, :4], 0, 1)); ok(np.moveaxis(a[:3, :4], 0, 1)); ok(np.rollaxis(a[:4, :5], 0, 2))
ok(np.expand_dims(a[:5, :6], (0, 2))); ok(np.squeeze(a[None, :3, None, :4]))
ok(np.broadcast_to(y[:5], (7, 5))); ok(np.broadcast_arrays(y[:5], a[:5, :5].T)[0])
ok(np.atleast_1d(3.0)); ok(np.atleast_2d(y[:5])); ok(np.atleast_3d(a[:5, :5]))
ok(np.concatenate([a[:20], a[30:50].reshape(20, 80)], axis=0))
ok(np.concatenate([b[:30], b[40:70]], axis=1))
ok(np.stack([y[:100], y[100:200]], axis=0)); ok(np.vstack([y[:50], y[50:100]]))
ok(np.hstack([y[:50], y[50:100]])); ok(np.dstack([a[:10, :10], a[10:20, :10]]))
ok(np.column_stack([y[:100], y[100:200]])); ok(np.row_stack([y[:30], y[30:60]]))
ok(np.block([[a[:5, :5], a[5:10, :5]], [a[10:15, :5], a[15:20, :5]]]))
for f in (np.split, np.array_split, np.hsplit, np.vsplit, np.dsplit):
    try:
        ok(f(a[:20], 4)[0])
    except Exception:
        pass
ok(np.repeat(y[:100], 3)); ok(np.repeat(a[:5, :6], 2, axis=1))
ok(np.tile(y[:50], 7)); ok(np.tile(a[:3, :4], (2, 3)))
for mode in ("constant", "edge", "reflect", "symmetric", "linear_ramp", "maximum", "minimum", "mean", "median", "wrap"):
    try:
        ok(np.pad(a[:8, :8], ((2, 3), (1, 4)), mode=mode))
    except Exception:
        pass
ok(np.pad(y[:100], (10, 20), "constant", constant_values=-1))
ok(np.flip(a[:5, :6])); ok(np.fliplr(a[:5, :6])); ok(np.flipud(a[:5, :6])); ok(np.rot90(a[:5, :5], 2))
ok(np.roll(a[:5, :6], 2, axis=1)); ok(np.resize(y[:50], 333)); ok(np.trim_zeros(np.array([0, 0, 1, 2, 0, 0, 3, 0])))
ok(np.unique(rng.integers(0, 100, 5000), return_index=True, return_counts=True, return_inverse=True)[0][:20])
ok(np.extract(a[:10, :10] > 0, a[:10, :10])); ok(np.compress(a[:20, 0] > 0, a[:20], axis=0))
ok(np.choose(rng.integers(0, 4, 100), [y[:100], y[100:200], y[200:300], y[300:400]]))
ok(np.select([y[:100] < -1, y[:100] < 0, y[:100] < 1], [-3, -2, 2], default=3))
ok(np.where(a[:30] > 0.5, a[:30], 0.0)); ok(np.clip(y, -1.5, 1.5)); ok(np.clip(ints, -10, 10))
ok(np.nan_to_num(m[:5, :20], nan=0.0, posinf=9.0, neginf=-9.0))
ok(np.around(y, 3)); ok(np.round(y[:50])); ok(np.fix(y)); ok(np.unwrap(np.cumsum(y[:100]) / 10))
ok(np.interp(np.linspace(0, 100, 301), np.linspace(0, 100, 101), y[:101]))
ok(np.convolve(y[:200], np.hanning(15), mode="same")); ok(np.correlate(y[:200], np.hanning(15), mode="same"))
ok(np.trapezoid(y[:500], dx=0.01)); ok(np.diff(np.diff(y[:100])))
ok(np.apply_along_axis(lambda r: r.sum(), 1, a[:20, :20])); ok(np.apply_over_axes(np.sum, a[:10, :10], [0, 1]))
ok(np.vectorize(lambda v: v * v + 1)(y[:100])); ok(np.frompyfunc(lambda u, v: u + v, 2, 1)(y[:50], y[50:100]).astype(float))
ok(np.lib.stride_tricks.sliding_window_view(y[:200], 16)[::7, 0])

# ---- indexing / gather / scatter / diagonal / mesh ----
idx = rng.integers(0, 60, 500)
ok(a[idx, rng.integers(0, 80, 500)]); ok(a[rng.integers(0, 60, (20, 20)), :][..., :5])
ok(a[a > 0.5][:100]); ok(a[:, [1, 5, 7, 9]].sum(axis=0))
ok(np.take(y[:100], [0, 5, 9, 50, 99])); ok(np.take_along_axis(a[:10, :10], rng.integers(0, 10, (10, 10)), axis=1))
c = a[:30, :20].copy(); np.put(c, [0, 5, 9], [1.0, 2.0, 3.0]); ok(c)
np.putmask(c, c > 0.5, -c); ok(c)
ok(np.put_along_axis(c, rng.integers(0, 20, (30, 1)), 0.0, axis=1))
ok(a[:20, :20][np.ix_([0, 3, 7], [1, 4, 9])])
ok(np.ix_(np.arange(3), np.arange(4))[1]); ok(np.ravel_multi_index(([1, 2, 3], [4, 5, 6]), (10, 10)))
ok(np.unravel_index(np.array([12, 34, 56]), (10, 10)))
ok(np.argmax(a[:20, :20], axis=1)); ok(np.argsort(y[:500])); ok(np.argpartition(y[:500], 50)[:20])
ok(np.lexsort((y[:200], rng.integers(0, 10, 200))))
for kind in ("quicksort", "mergesort", "heapsort", "stable", "introselect"):
    try:
        ok(np.sort(y[:500], kind=kind)[:10])
    except Exception:
        ok(kind == "")
ok(np.sort_complex(rng.normal(size=200) + 1j * rng.normal(size=200))[:10])
ok(np.partition(y[:500], 50)[:50]); ok(np.searchsorted(np.arange(100), np.array([10, 25, 99])))
ok(np.sort(y[:200])[::-1]); ok(np.unique(np.round(y[:500], 1))[:10])
ok(np.Pdist if hasattr(np, "Pdist") else np.sqrt(((y[:10, None] - y[None, :10]) ** 2).sum(-1)))
ok(np.fill_diagonal(c, 1.0)); ok(np.diag_indices_from(c[:5, :5])[0]); ok(np.diagonal(a[:10, :10]))
ok(np.argwhere(a[:10, :10] > 1.2)); ok(np.unique(a[:20], return_inverse=True)[1])

# ---- einsum / matrix products ----
u = rng.normal(size=(40, 50)); v = rng.normal(size=(50, 30)); w = rng.normal(size=(60, 40))
ok(u @ v); ok(np.dot(u, v)); ok(np.matmul(u, v)); ok(np.vdot(y[:100], y[100:200]))
ok(np.inner(y[:50], y[50:100])); ok(np.outer(y[:20], y[20:40])); ok(np.tensordot(u, v, axes=1))
ok(np.kron(a[:6, :6], np.eye(3))); ok(np.einsum("ij,jk->ik", u, v))
ok(np.einsum("ij,ij->i", u, u)); ok(np.einsum("ij,jk,kl->il", u, v, rng.normal(size=(30, 25)), optimize=True))
ok(np.einsum("...ij,...ij->...i", a[:10, :10], a[10:20, :10]))
ok(np.einsum_path("ij,jk,kl->il", u, v, rng.normal(size=(30, 25)), optimize="optimal")[1])
ok(np.trace(a[:20, :20])); ok(np.einsum("ii->", a[:30, :30])); cv = rng.normal(size=(50, 3)); ok(np.cross(cv[:25], cv[25:]))
ok(np.linalg.multi_dot([u, v, rng.normal(size=(30, 20))]))
A = rng.normal(size=(120, 120)) + np.eye(120) * 6
B = rng.normal(size=(120, 80))
ok(np.linalg.det(A)); ok(np.linalg.slogdet(A)[1]); ok(np.linalg.inv(A)[:3, :3]); ok(np.linalg.solve(A, B)[:3, :3])
ok(np.linalg.lstsq(u, rng.normal(size=40), rcond=None)[0][:5]); ok(np.linalg.qr(A[:60, :60])[1][:3, :3])
ok(np.linalg.svd(A[:60, :60], full_matrices=False)[1]); vals, vecs = np.linalg.eigh(A[:50, :50]); ok(vals[:10])
ok(np.linalg.eigvals(A[:40, :40])[:5]); ok(np.linalg.cholesky(A[:40, :40] @ A[:40, :40].T + np.eye(40))[:3, :3])
ok(np.linalg.norm(A)); ok(np.linalg.norm(u, axis=0)[:10]); ok(np.linalg.matrix_rank(u[:20, :20]))
ok(np.linalg.pinv(u[:30, :20])[:3, :3]); ok(np.linalg.trace(A[:10, :10]) if hasattr(np.linalg, "trace") else np.trace(A[:10, :10]))

# ---- fft / polynomial / random ----
sig = rng.normal(size=2048) + 1j * rng.normal(size=2048)
ok(np.fft.fft(sig)[:10]); ok(np.fft.ifft(np.fft.fft(sig))[:5].real); ok(np.fft.rfft(sig.real)[:10])
ok(np.fft.irfft(np.fft.rfft(sig.real), n=2048)[:5]); ok(np.fft.fft2(rng.normal(size=(64, 64)))[:3, :3])
ok(np.fft.ifft2(np.fft.fft2(rng.normal(size=(32, 48))))[:3, :3]); ok(np.fft.fftfreq(64)[:8]); ok(np.fft.rfftfreq(64)[:8])
ok(np.fft.fftshift(np.fft.fft(sig[:256]))[:8]); ok(np.fft.ifftshift(np.arange(64))[:5])
xs = np.linspace(-3, 3, 501)
coef = np.polyfit(xs, np.sin(xs) + 0.1 * xs ** 2, 7)
for f in (np.polyval, np.polyder, np.polyint):
    try:
        ok(f(coef, xs)[:50] if f is np.polyval else f(coef))
    except Exception:
        pass
ok(np.roots(coef)); ok(np.polyadd(coef, [1, 2, 3])); ok(np.polymul(coef, [2, 1])); ok(np.polydiv(coef, [1, -1])[0])
ok(np.polyval(np.polynomial.Polynomial.fit(xs, np.cos(xs), 6).convert().coef, xs)[:10])
ok(np.polynomial.chebyshev.chebval(xs[:50], [1, 2, 3, 4]))
ok(rng.integers(0, 100, size=(30, 30))); ok(rng.random(500)); ok(rng.normal(size=500)); ok(rng.uniform(-1, 1, 500))
ok(rng.standard_normal(500)); ok(rng.choice(500, 300, replace=False)); ok(rng.permutation(200)); ok(rng.beta(2, 5, 300))
ok(rng.gamma(2.0, 1.5, 300)); ok(rng.binomial(20, 0.3, 300)); ok(rng.poisson(4.0, 300)); ok(rng.multivariate_normal(np.zeros(5), np.eye(5), 100))
ok(rng.exponential(1.5, 300)); ok(rng.laplace(size=300)); ok(rng.logistic(size=300)); ok(rng.chisquare(5, 300))
ok(rng.f(5, 9, 300)); ok(rng.triangular(0, 0.5, 1, 300)); ok(np.random.RandomState(7).randn(200))

# ---- datetime / timedelta / complex / strings / masked ----
d = np.arange("2026-01-01", "2026-12-31", dtype="datetime64[D]")
td = rng.integers(1, 1000, 300).astype("timedelta64[D]")
ok((d[:300] + td).astype("datetime64[M]").astype(int)); ok((d[300:364] - d[:64]).astype(int))
ok(np.datetime_as_string(d[:50], unit="D") == np.datetime_as_string(d[:50]))
ok(np.is_busday(d[:100])); ok(np.busday_count("2026-01-01", "2026-12-01"))
z = rng.normal(size=400) + 1j * rng.normal(size=400)
ok(np.angle(z)); ok(np.real(z)); ok(np.imag(z)); ok(np.conj(z)); ok(np.abs(z)); ok(np.exp(z)); ok(np.sqrt(z))
ma = np.ma.array(a[:10, :10], mask=a[:10, :10] < -0.5)
ok(ma.mean()); ok(ma.filled(0.0)); ok(np.ma.median(ma)); ok(np.ma.sum(ma, axis=0))

# ---- IO ----
buf = io.BytesIO(); np.save(buf, a); buf.seek(0); ok(np.load(buf).sum())
buf2 = io.BytesIO(); np.savez(buf2, a=a[:5, :5], x=y[:20]); buf2.seek(0)
loaded = np.load(buf2); ok(loaded["a"]); ok(loaded["x"])
buf3 = io.BytesIO(); np.savez_compressed(buf3, m=m[:20, :20]); buf3.seek(0); ok(np.load(buf3)["m"][0, 0])
tdir = tempfile.mkdtemp(prefix="numpyc-")
with open(os.path.join(tdir, "a.npy"), "wb") as f:
    np.save(f, u[:10, :10])
ok(np.load(os.path.join(tdir, "a.npy"))[0, 0])
txt = os.path.join(tdir, "t.csv")
with open(txt, "w") as f:
    np.savetxt(f, a[:30, :20], delimiter=",", fmt="%.4f", header="c1,c2", comments="# ")
ok(np.loadtxt(txt, delimiter=",", skiprows=1)[0, 0]); ok(np.genfromtxt(txt, delimiter=",", skip_header=1)[0, 0])
try:
    ok(np.fromregex(io.StringIO("3.14 abc 12\n2.5 xyz 7\n"), r"(\d+\.\d+) (\w+) (\d+)", [("v", "f8"), ("w", "U4"), ("n", "i4")])["n"])
except Exception:
    pass
print("numpy-core-ok", len(out), sum(out) % 1000003)
