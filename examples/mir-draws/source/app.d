import dstan;
import std.exception : enforce;
import summaries : diagnostics, summarize;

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
    writeln("           mean       sd     2.5%      25%      50%      75%    97.5%");
    void printRow(string name, string label)
    {
        auto s = summarize(fit, name);
        writefln("%-6s %8.2f %8.2f %8.2f %8.2f %8.2f %8.2f %8.2f",
            label, s.mean, s.sd, s.lower, s.q25, s.median, s.q75, s.upper);
    }
    if (correlated)
    {
        printRow("x.1", "x[1]");
        printRow("x.2", "x[2]");
    }
    else printRow("theta", "theta");
    printRow("lp__", "lp__");

    writefln("\nNUTS diagnostics (maximum tree depth %d)", options.maxTreeDepth);
    writeln("Chain    Divergences    Max depth hits");
    foreach (chain; 0 .. fit.shape[0])
    {
        auto d = diagnostics(fit, chain, options.maxTreeDepth);
        writefln("%5d %14d %17d", options.firstChainId + chain, d.divergences, d.maxDepthHits);
    }
}
