import dstan;
import std.exception : enforce;
import posterior : McmcWorkspace;
import summaries : diagnostics, summaryHeader, summaryRow;

void main(string[] args)
{
    import std.path : baseName, stripExtension;
    import std.stdio : writefln, writeln;

    enforce(args.length >= 2, "Pass normal.stan or correlated.stan and optional Windows DLL directories");
    const modelName = baseName(args[1]).stripExtension;
    const correlated = modelName == "correlated";
    auto model = Model(compileModel(args[1]), correlated ? "{}" : `{"mu": 2.5}`, 123, args[2 .. $]);
    SampleOptions options;
    options.seed = 321;
    options.chains = 4;
    options.draws = 4000;
    options.saveWarmup = true;
    auto fit = model.sample(options);

    const draws = fit.shape[1] - fit.savedWarmup;
    writefln("Inference for Stan model %s", modelName);
    writefln("%d chains, each with iter=%d, warmup=%d, thin=1",
        fit.shape[0], options.warmup + draws, options.warmup);
    writefln("%d post-warmup draws per chain, %d total\n", draws, draws * fit.shape[0]);
    writeln(summaryHeader);
    auto work = McmcWorkspace(draws * fit.shape[0], draws);
    if (correlated)
    {
        writeln(summaryRow(fit, "x.1", "x[1]", work));
        writeln(summaryRow(fit, "x.2", "x[2]", work));
    }
    else writeln(summaryRow(fit, "theta", "theta", work));
    writeln(summaryRow(fit, "lp__", "lp__", work));

    writefln("\nNUTS diagnostics (maximum tree depth %d)", options.maxTreeDepth);
    writeln("Chain    Divergences    Max depth hits");
    foreach (chain; 0 .. fit.shape[0])
    {
        auto d = diagnostics(fit, chain, options.maxTreeDepth);
        writefln("%5d %14d %17d", options.firstChainId + chain, d.divergences, d.maxDepthHits);
    }
}
