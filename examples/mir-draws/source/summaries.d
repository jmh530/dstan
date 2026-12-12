module summaries;

import columns : posteriorColumn;
import dstan : Draws;

struct Summary
{
    double mean, sd, lower, q25, median, q75, upper;
}

/**
Params:
    fit = NUTS draws with at least two finite posterior observations across chains.
    name = Exact flattened name of the output to pool.
Returns: The pooled mean, sample standard deviation and type 7 quantiles at
    2.5%, 25%, 50%, 75% and 97.5%, excluding saved warmup. The draw buffer stays in order.
Throws: Exception if the named output is absent.
*/
Summary summarize(Draws fit, string name)
{
    import mir.ndslice : sliced;
    import mir.stat.descriptive.univariate : mean, standardDeviation, quantile;

    // Pool only this output. Quantile selection may reorder the scratch space.
    const n = fit.shape[1] - fit.savedWarmup;
    auto pooled = new double[fit.shape[0] * n];
    foreach (chain; 0 .. fit.shape[0])
    {
        auto column = posteriorColumn(fit, chain, name);
        foreach (i; 0 .. n)
            pooled[chain * n + i] = column[i];
    }
    auto values = pooled.sliced;
    const average = values.mean;
    const sd = values.standardDeviation;
    auto q = values.quantile!("type7", true)(0.025, 0.25, 0.5, 0.75, 0.975);
    return Summary(average, sd, q[0], q[1], q[2], q[3], q[4]);
}

unittest
{
    import std.math : abs, sqrt;
    auto fit = Draws([99., 0., 4., 10., 2., 20., 88., 0., 1., 30., 3., 40.],
        ["x.1", "x.2"], [2, 3, 2], 1);
    auto original = fit.values.dup;
    auto s = summarize(fit, "x.1");
    assert(s.mean == 2.5 && abs(s.sd - sqrt(5.0 / 3)) < 1e-12);
    assert(abs(s.lower - 1.075) < 1e-12 && abs(s.upper - 3.925) < 1e-12);
    assert(s.q25 == 1.75 && s.median == 2.5 && s.q75 == 3.25);
    assert(summarize(fit, "x.2").median == 25);
    assert(fit.values == original);
}

struct ChainDiagnostics
{
    size_t divergences, maxDepthHits;
}

/**
Params:
    fit = NUTS draws with valid divergence and tree depth columns.
    chain = Zero-based chain index.
    maxTreeDepth = Depth limit used when sampling the fit.
Returns: Counts of divergent transitions and transitions at or above the
    depth limit for this chain after warmup.
Throws: Exception if either diagnostic column is absent.
*/
ChainDiagnostics diagnostics(Draws fit, size_t chain, int maxTreeDepth)
{
    auto divergent = posteriorColumn(fit, chain, "divergent__");
    auto depth = posteriorColumn(fit, chain, "treedepth__");
    ChainDiagnostics result;
    foreach (i; 0 .. divergent.length)
    {
        if (divergent[i] == 1) ++result.divergences;
        if (depth[i] >= maxTreeDepth) ++result.maxDepthHits;
    }
    return result;
}

unittest
{
    auto fit = Draws([1., 8., 0., 3., 1., 4., 1., 8., 0., 4., 0., 5.],
        ["divergent__", "treedepth__"], [2, 3, 2], 1);
    assert(diagnostics(fit, 0, 4) == ChainDiagnostics(1, 1));
    assert(diagnostics(fit, 1, 4) == ChainDiagnostics(0, 2));
    assert(diagnostics(fit, 1, 5) == ChainDiagnostics(0, 1));
    auto unsaved = Draws(fit.values, fit.names, fit.shape);
    assert(diagnostics(unsaved, 0, 4) == ChainDiagnostics(2, 2));
}
