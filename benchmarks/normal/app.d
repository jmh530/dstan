import core.time : MonoTime;
import dstan;
import std.conv : to;
import std.digest : toHexString;
import std.digest.sha : sha256Of;
import std.exception : enforce;
import std.json : JSONValue;
import std.stdio : writeln;

private size_t peakRssKiB()
{
    import std.file : readText;
    import std.string : split, splitLines, startsWith;
    foreach (line; readText("/proc/self/status").splitLines)
        if (line.startsWith("VmHWM:"))
            return line.split[1].to!size_t;
    throw new Exception("Cannot read VmHWM from /proc/self/status");
}

void main(string[] args)
{
    enforce(args.length == 7, "Expected library, repetitions, draws, columns, data and method");
    const repetitions = args[2].to!int;
    const draws = args[3].to!int;
    const columns = args[4].to!size_t;
    const reuse = args[6] == "dstan_into";
    enforce(reuse || args[6] == "dstan", "Unknown DStan method");
    enforce(repetitions > 0 && draws > 0 && columns >= 8, "Invalid benchmark dimensions");

    auto start = MonoTime.currTime;
    auto model = Model(args[1], args[5], 321);
    const setupNs = (MonoTime.currTime - start).total!"nsecs";
    enforce(model.names.length == columns, "Unexpected DStan column count");

    SampleOptions options;
    options.seed = 321;
    options.chains = options.threads = 1;
    options.warmup = 1000;
    options.draws = draws;
    const size_t[3] shape = [1, cast(size_t) draws, columns];
    double[] buffer;
    long bufferNs;
    if (reuse)
    {
        start = MonoTime.currTime;
        buffer = new double[model.requiredCount(options)];
        bufferNs = (MonoTime.currTime - start).total!"nsecs";
    }

    JSONValue[] fits;
    foreach (_; 0 .. repetitions)
    {
        Draws fit;
        start = MonoTime.currTime;
        if (reuse)
        {
            const count = model.sampleInto(buffer, options);
            fit = Draws(buffer[0 .. count], model.names, shape);
        }
        else fit = model.sample(options);
        const sampleNs = (MonoTime.currTime - start).total!"nsecs";
        enforce(fit.shape == shape, "Unexpected DStan draw shape");

        start = MonoTime.currTime;
        auto theta = fit.posteriorColumn(0, "theta");
        double sum = 0;
        foreach (value; theta) sum += value;
        const mean = sum / theta.length;
        const readNs = (MonoTime.currTime - start).total!"nsecs";

        const digest = sha256Of(cast(const(ubyte)[]) fit.values).toHexString;
        fits ~= JSONValue(["sample_ns": JSONValue(sampleNs), "theta_mean_ns": JSONValue(readNs),
            "theta_mean": JSONValue(mean), "sha256": JSONValue(digest.idup)]);
    }
    writeln(JSONValue(["setup_ns": JSONValue(setupNs), "buffer_ns": JSONValue(bufferNs),
        "peak_rss_kib": JSONValue(peakRssKiB()), "fits": JSONValue(fits)]));
}
