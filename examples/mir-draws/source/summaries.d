module summaries;

import columns : posteriorColumn;
import dstan : Draws;

immutable probabilities = [0.025, 0.25, 0.5, 0.75, 0.975];

unittest
{
    import posterior : McmcWorkspace, Statistic, summarizeDraws;
    import std.math : abs, sqrt;
    auto fit = Draws([99., 0., 4., 10., 2., 20., 88., 0., 1., 30., 3., 40.],
        ["x.1", "x.2"], [2, 3, 2], 1);
    auto original = fit.values.dup;
    auto work = McmcWorkspace(4);
    double[probabilities.length] q;
    auto s = summarizeDraws!(Statistic.moments)(fit["x.1"], work, probabilities, q[]);
    assert(s.mean == 2.5 && abs(s.sd - sqrt(5.0 / 3)) < 1e-12);
    assert(abs(q[0] - 1.075) < 1e-12 && abs(q[4] - 3.925) < 1e-12);
    assert(q[1] == 1.75 && q[2] == 2.5 && q[3] == 3.25);
    summarizeDraws!(Statistic.moments)(fit["x.2"], work, probabilities, q[]);
    assert(q[2] == 25 && fit.values == original);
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
