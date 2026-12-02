"""Compare a D integration summary to Python using the same compiled normal model."""
import json
import math
import re
import sys
from pathlib import Path

import numpy as np
import tinystan
from tinystan.model import HMCMetric

library, summary, prefix, mode = sys.argv[1:]
threads = {"serial": 1, "parallel": 2}[mode]
model = tinystan.Model(library)
if mode == "serial":
    # Compare the binary64 bits so a lost negative zero is visible.
    values = json.loads(Path(prefix + ".input-floats.json").read_text(encoding="utf-8"))["x"]
    bits = np.fromfile(prefix + ".input-floats.bin", dtype=np.uint64)
    np.testing.assert_array_equal(np.asarray(values).view(np.uint64), bits)

    fit = model.sample(
        '{"mu":2.5}', num_chains=1, seed=321, num_warmup=1000,
        num_samples=4000, num_threads=1,
    )
    assert fit.data.shape == (1, 4000, 8)
    assert fit.raw_parameters == [
        "lp__", "accept_stat__", "stepsize__", "treedepth__", "n_leapfrog__",
        "divergent__", "energy__", "theta",
    ]
    theta = fit["theta"].reshape(-1)
    match = re.search(r"shape=\[1, 4000, 8\] mean=([\d.]+) sd=([\d.]+)", Path(summary).read_text())
    assert match, "D summary missing"
    for reference, observed in zip((theta.mean(), theta.std(ddof=1)), match.groups()):
        assert math.isclose(reference, float(observed), abs_tol=1e-10)

    schedule = model.sample(
        {"mu": 2.5}, num_chains=2, id=7, seed=321, num_warmup=180, num_samples=12,
        save_warmup=True, num_threads=1, gamma=0.08, kappa=0.65, t0=6,
        init_buffer=20, term_buffer=35, window=15,
    )
    draws = np.fromfile(prefix + ".nuts-schedule").reshape(2, 192, 8)
    np.testing.assert_allclose(draws, schedule.data, rtol=1e-10, atol=1e-10)

    lognormal = tinystan.Model(str(Path(library).with_name("lognormal_model.so")))
    for adjust, suffix in [(False, ".opt-lognormal"), (True, ".opt-lognormal-adjusted")]:
        reference = lognormal.optimize({}, init={"theta": 2}, seed=1, num_threads=1, jacobian=adjust)
        np.testing.assert_allclose(np.fromfile(prefix + suffix), reference.data, rtol=1e-10, atol=1e-10)
        approx = lognormal.laplace_sample(reference, {}, seed=987, num_draws=20, num_threads=1, jacobian=adjust)
        draws = np.fromfile(prefix + suffix.replace(".opt-", ".laplace-")).reshape(approx.data.shape)
        np.testing.assert_allclose(draws, approx.data, rtol=1e-10, atol=1e-10)

    correlated = tinystan.Model(str(Path(library).with_name("correlated_model.so")))
    first_step = model.optimize({"mu": 2.5}, init={"theta": -2}, seed=321, num_threads=1,
                                num_iterations=1, init_alpha=0.25)
    np.testing.assert_allclose(np.fromfile(prefix + ".opt-initial-step"), first_step.data, rtol=1e-10, atol=1e-10)
    history_one = correlated.optimize({}, init={"x": [2, -1]}, max_history_size=1, seed=1, num_threads=1)
    np.testing.assert_allclose(np.fromfile(prefix + ".opt-history-one"), history_one.data, rtol=1e-10, atol=1e-10)
    for reason, setting, tolerance in [(10, "tol_param", 10), (20, "tol_obj", 10),
                                       (21, "tol_rel_obj", 1e17), (30, "tol_grad", 10),
                                       (31, "tol_rel_grad", 1e17)]:
        reference = correlated.optimize({}, seed=321, id=7, init_radius=0.5, num_threads=1,
                                        **{setting: tolerance})
        assert reference.data[1] == reason
        np.testing.assert_allclose(np.fromfile(f"{prefix}.opt-tolerance-{reason}"), reference.data,
                                   rtol=1e-10, atol=1e-10)

    structured = tinystan.Model(str(Path(library).with_name("structured_model.so")))
    external = structured.laplace_sample({"x": [0, 0]}, {}, jacobian=False, calculate_lp=False,
                                         num_draws=20, seed=987, num_threads=1)
    actual = np.fromfile(prefix + ".laplace-json-structured").reshape(external.data.shape)
    assert np.isnan(actual[:, 0]).all() and np.isnan(external.data[:, 0]).all()
    np.testing.assert_allclose(actual[:, 1:], external.data[:, 1:], rtol=1e-10, atol=1e-10)
    path = structured.pathfinder({}, inits={"x": [2, -1]}, seed=321, num_paths=1,
                                 num_draws=100, calculate_lp=False, psis_resample=False, num_threads=1)
    assert path.raw_parameters[:3] == ["lp_approx__", "lp__", "path__"]
    assert path.data.shape == (100, 18)
    np.testing.assert_allclose(np.fromfile(prefix + ".pathfinder").reshape(path.data.shape),
                               path.data, rtol=1e-10, atol=1e-10, equal_nan=True)
    for suffix, initial_step in [(".pathfinder-history-one", 0.001), (".pathfinder-initial-step", 0.25)]:
        path = correlated.pathfinder({}, inits={"x": [2, -1]}, seed=321, num_paths=1, num_draws=40,
                                     max_history_size=1, init_alpha=initial_step, calculate_lp=False,
                                     psis_resample=False, num_threads=1)
        actual = np.fromfile(prefix + suffix).reshape(40, 5)
        np.testing.assert_allclose(actual, path.data, rtol=1e-10, atol=1e-10, equal_nan=True)
    for draws in (7, 14):
        reference = correlated.pathfinder(
            {}, seed=321, id=7, num_paths=1, num_draws=draws, num_elbo_draws=9,
            init_radius=0.5, tol_obj=1e-10, tol_rel_obj=1e3, tol_grad=1e-6, tol_rel_grad=1e5,
            tol_param=1e-7, num_iterations=8, calculate_lp=(draws <= 9), psis_resample=False, num_threads=1,
        )
        actual = np.fromfile(f"{prefix}.pathfinder-controls-{draws}").reshape(draws, 5)
        np.testing.assert_allclose(actual, reference.data, rtol=1e-10, atol=1e-10, equal_nan=True)
    for label, optimized in [
        ("normal", model.optimize({"mu": 2.5}, init={"theta": -2}, seed=321, num_threads=1)),
        ("structured", structured.optimize({}, seed=1, num_threads=1)),
    ]:
        assert optimized.raw_parameters[:2] == ["lp__", "converged__"]
        np.testing.assert_allclose(np.fromfile(f"{prefix}.opt-{label}"), optimized.data, rtol=1e-10, atol=1e-10)
        source, data, rows = (model, {"mu": 2.5}, 4000) if label == "normal" else (structured, {}, 20)
        approx = source.laplace_sample(optimized, data, seed=987, num_draws=rows, num_threads=1, jacobian=False)
        assert approx.raw_parameters[:2] == ["log_p__", "log_q__"]
        draws = np.fromfile(f"{prefix}.laplace-{label}").reshape(approx.data.shape)
        np.testing.assert_allclose(draws, approx.data, rtol=1e-10, atol=1e-10)
    for metric in (HMCMetric.UNIT, HMCMetric.DIAGONAL, HMCMetric.DENSE):
        base = f"{prefix}.{metric.name.lower()}"
        settings = dict(num_chains=2, seed=321, num_warmup=200, num_samples=20, num_threads=1, metric=metric)
        tuned = structured.sample("{}", save_inv_metric=True, **settings)
        if metric == HMCMetric.UNIT:
            np.testing.assert_array_equal(tuned["grid"][0, 0], [[11, 12, 13], [21, 22, 23]])
            np.testing.assert_array_equal(tuned["points"][0, 0], [[101, 102, 103], [201, 202, 203]])
        np.testing.assert_allclose(np.fromfile(base + ".step-sizes"), tuned.stepsize, rtol=1e-10, atol=1e-10)
        initial_metric = None
        if metric != HMCMetric.UNIT:
            initial_metric = tuned.inv_metric
            np.testing.assert_allclose(np.fromfile(base + ".inverse-metric"), initial_metric.ravel(), rtol=1e-10, atol=1e-10)
        reused = structured.sample("{}", init_inv_metric=initial_metric, adapt=False, **settings)
        np.testing.assert_allclose(np.fromfile(base + ".reused").reshape(reused.data.shape), reused.data, rtol=1e-10, atol=1e-10)
        for adapt in (False, True):
            reference = structured.sample(
                "{}", num_chains=2, seed=321, num_warmup=200, num_samples=20,
                num_threads=1, save_warmup=True, metric=metric, adapt=adapt,
            )
            suffix = "adapted" if adapt else "fixed"
            draws = np.fromfile(f"{prefix}.{metric.name.lower()}.{suffix}", dtype=np.float64)
            np.testing.assert_allclose(draws.reshape(reference.data.shape), reference.data, rtol=1e-10, atol=1e-10)
            if metric == HMCMetric.UNIT:
                continue
            initial = (np.array([[0.5, 2.0], [1.5, 0.75]]) if metric == HMCMetric.DIAGONAL else
                       np.array([[[0.5, 0.25], [0.25, 2.0]], [[1.5, -0.125], [-0.125, 0.75]]]))
            reference = structured.sample(
                "{}", num_chains=2, seed=321, num_warmup=200, num_samples=20, num_threads=1,
                save_warmup=True, metric=metric, adapt=adapt, init_inv_metric=initial,
            )
            draws = np.fromfile(f"{prefix}.{metric.name.lower()}.{suffix}.initial", dtype=np.float64)
            np.testing.assert_allclose(draws.reshape(reference.data.shape), reference.data, rtol=1e-10, atol=1e-10)

# Compare each chain's complete draw matrix, including all diagnostic columns.
for save_warmup, rows, suffix in [(False, 4000, ""), (True, 5000, ".warmup")]:
    reference = model.sample(
        '{"mu":2.5}', num_chains=2, id=1, seed=321, num_warmup=1000,
        num_samples=4000, num_threads=threads, save_warmup=save_warmup,
    )
    assert reference.data.shape == (2, rows, 8)
    draws = np.fromfile(f"{prefix}.{mode}{suffix}", dtype=np.float64).reshape(reference.data.shape)
    np.testing.assert_allclose(draws, reference.data, rtol=1e-10, atol=1e-10)
for suffix, settings in [
    ("initialized", dict(inits=[{"theta": -2}, {"theta": 2}], init_radius=0.75)),
    ("zero-radius", dict(inits="{}", init_radius=0.0)),
    ("step-size", dict(stepsize=0.25)),
    ("adapt-delta", dict(stepsize=0.25, delta=0.9)),
    ("no-adapt", dict(stepsize=0.25, adapt=False)),
    ("jitter", dict(stepsize=0.25, stepsize_jitter=0.25)),
    ("depth", dict(stepsize=0.25, max_depth=1)),
]:
    reference = model.sample(
        '{"mu":2.5}', num_chains=2, id=1, seed=321, num_warmup=100,
        num_samples=20, num_threads=threads, save_warmup=True,
        **settings,
    )
    draws = np.fromfile(f"{prefix}.{mode}.{suffix}", dtype=np.float64).reshape(2, 120, 8)
    np.testing.assert_allclose(draws, reference.data, rtol=1e-10, atol=1e-10)
print(f"{mode}: both chains match Python for all tested NUTS settings")
