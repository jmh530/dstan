import dstan;
import std.stdio : writeln;

void main(string[] args)
{
    import std.exception : enforce;
    enforce(args.length >= 2, "Pass the path to normal.stan and any Windows DLL directories");
    auto model = Model(compileModel(args[1]), toStanJson(["mu": 2.5]), 123, args[2 .. $]);
    SampleOptions options;
    options.seed = 321;
    options.draws = 4000;
    auto result = model.sample(options);
    model.close();
    writeln(result.shape, " ", result.names);
    auto theta = result.posteriorColumn(0, "theta");
    double sum = 0;
    foreach (value; theta) sum += value;
    writeln("Posterior mean of theta: ", sum / theta.length);
}
