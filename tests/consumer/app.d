import dstan;
import std.algorithm.searching : canFind;
import std.exception : collectException;
import std.math : isFinite;

void main(string[] args)
{
    auto library = compileModel("normal.stan");
    auto dirs = args[1 .. $];
    auto error = collectException!StanException(Model(library, "{}", 123, dirs));
    assert(error !is null && error.msg.canFind("mu"));

    auto model = Model(library, toStanJson(["mu": 2.5]), 123, dirs);
    SampleOptions options;
    options.seed = 321;
    options.warmup = 100;
    options.draws = 64;
    auto fit = model.sample(options);
    model.close();

    auto theta = fit.posteriorColumn(0, "theta");
    assert(theta.length == options.draws);
    foreach (i; 0 .. theta.length)
        assert(isFinite(theta[i]) && theta[i] == fit[0, i, "theta"]);
}
