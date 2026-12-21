module summaries;

import columns : posteriorColumn;
import dstan : Draws;
import posterior : McmcWorkspace, Statistic, summarizeDraws;

immutable probabilities = [0.025, 0.25, 0.5, 0.75, 0.975];

unittest
{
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

enum summaryHeader = "           mean   se_mean       sd     2.5%      25%      50%      75%    97.5%  ess_bulk  ess_tail    Rhat";

/**
Params:
    fit = NUTS draws with saved rows in chain order.
    name = Flattened name of the scalar column to summarize.
    label = Parameter name to display in the first column.
    work = Reusable scratch space for all post-warmup draws across chains.
Returns: A formatted row of posterior moments, mean Monte Carlo standard
    error, five quantiles, bulk and tail ESS and rank-normalized split R-hat.
    Undefined statistics appear as nan.
Throws: Exception if the column is missing.
*/
string summaryRow(Draws fit, string name, string label, McmcWorkspace work)
{
    import std.format : format;

    enum stats = Statistic.moments | Statistic.error | Statistic.bulk |
        Statistic.tail | Statistic.convergence;
    double[probabilities.length] q;
    auto s = summarizeDraws!stats(fit[name], work, probabilities, q[]);
    return format!"%-6s %8.2f %9.4f %8.2f %8.2f %8.2f %8.2f %8.2f %8.2f %9.0f %9.0f %7.3f"(
        label, s.mean, s.mcse, s.sd, q[0], q[1], q[2], q[3], q[4], s.bulk, s.tail, s.rhat);
}

unittest
{
    import std.format : format;
    import std.string : split;

    auto fit = Draws([999., 1, 2, 4, 6, 3, 5, 7, 8, 888, 4, 1, 3, 2, 6, 8, 5, 7],
        ["x.1"], [2, 9, 1], 1);
    auto original = fit.values.dup;
    auto work = McmcWorkspace(16, 8);
    auto row = summaryRow(fit, "x.1", "x[1]", work);
    auto expected = summarizeDraws([[1., 2, 4, 6, 3, 5, 7, 8], [4., 1, 3, 2, 6, 8, 5, 7]]);
    assert(summaryHeader.split == ["mean", "se_mean", "sd", "2.5%", "25%", "50%",
        "75%", "97.5%", "ess_bulk", "ess_tail", "Rhat"]);
    assert(row.split == ["x[1]", "4.50", format!"%.4f"(expected.mcse), "2.37",
        "1.00", "2.75", "4.50", "6.25", "8.00", format!"%.0f"(expected.bulk),
        format!"%.0f"(expected.tail), format!"%.3f"(expected.rhat)], row);
    assert(fit.values == original);
}

unittest
{
    import std.format : format;
    import std.string : split;

    // The two ESS estimates must remain distinct at the table's precision.
    double[] chain = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
    auto fit = Draws(chain ~ chain, ["theta"], [2, 12, 1]);
    auto expected = summarizeDraws([chain, chain]);
    auto bulk = format!"%.0f"(expected.bulk);
    auto tail = format!"%.0f"(expected.tail);
    assert(bulk != tail);

    auto row = summaryRow(fit, "theta", "theta", McmcWorkspace(24, 12));
    assert(row.split[9 .. 11] == [bulk, tail], row);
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
