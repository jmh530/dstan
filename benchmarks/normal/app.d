import core.time : MonoTime;
import dstan;
import std.conv : to;
import std.exception : enforce;
import std.json : JSONValue;
import std.stdio : writeln;

void main(string[] args)
{
    enforce(args.length == 3, "Expected a compiled normal model and a repetition count");
    const repetitions = args[2].to!int;
    enforce(repetitions > 0, "Repetitions must be positive");

    auto start = MonoTime.currTime;
    auto model = Model(args[1], `{"mu":2.5}`, 321);
    const setupNs = (MonoTime.currTime - start).total!"nsecs";

    SampleOptions options;
    options.seed = 321;
    options.chains = options.threads = 1;
    options.warmup = 1000;
    options.draws = 4000;
    JSONValue[] fits;
    foreach (_; 0 .. repetitions)
    {
        start = MonoTime.currTime;
        auto fit = model.sample(options);
        const sampleNs = (MonoTime.currTime - start).total!"nsecs";
        enforce(fit.shape == [1, 4000, 8], "Unexpected DStan draw shape");

        start = MonoTime.currTime;
        auto theta = fit.posteriorColumn(0, "theta");
        double sum = 0;
        foreach (value; theta) sum += value;
        const mean = sum / theta.length;
        const readNs = (MonoTime.currTime - start).total!"nsecs";

        fits ~= JSONValue(["sample_ns": JSONValue(sampleNs), "theta_mean_ns": JSONValue(readNs),
            "theta_mean": JSONValue(mean)]);
    }
    writeln(JSONValue(["setup_ns": JSONValue(setupNs), "fits": JSONValue(fits)]));
}
