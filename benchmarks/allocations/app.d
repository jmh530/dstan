import core.memory : GC;
import dstan;
import posterior.result : DrawLayout;
import std.conv : to;
import std.digest : toHexString;
import std.digest.sha : sha256Of;
import std.exception : enforce;
import std.math : abs;
import std.stdio : writeln;

// Snapshot the cumulative counter around one operation at a time. Keep
// validation, hashing and formatting outside all measured intervals.
private void profile(string library, int draws, size_t columns, bool reuseFirst)
{
    auto data = columns == 8 ? `{"mu":2.5}` :
        `{"mu":2.5,"extra":` ~ (columns - 8).to!string ~ "}";
    SampleOptions options;
    options.seed = 321;
    options.chains = options.threads = 1;
    options.warmup = 1000;
    options.draws = draws;
    const size_t[3] shape = [1, cast(size_t) draws, columns];

    auto start = GC.allocatedInCurrentThread();
    auto model = Model(library, data, options.seed);
    const setupBytes = GC.allocatedInCurrentThread() - start;
    scope(exit) model.close();
    enforce(model.names.length == columns, "Unexpected column count");

    start = GC.allocatedInCurrentThread();
    const count = model.requiredCount(options);
    const countBytes = GC.allocatedInCurrentThread() - start;
    enforce(count == draws * columns, "Unexpected buffer size");

    start = GC.allocatedInCurrentThread();
    auto buffer = new double[count];
    const bufferBytes = GC.allocatedInCurrentThread() - start;
    enforce(bufferBytes >= count * double.sizeof, "GC counter missed the output buffer");

    auto layout = DrawLayout(model.names);
    foreach (i; 0 .. 5)
    {
        Draws fresh, borrowed;
        ulong sampleBytes, intoBytes, wrapBytes;
        foreach (reuse; [reuseFirst, !reuseFirst])
        {
            if (reuse)
            {
                // Identical seeds could otherwise hide values left by the last fit.
                buffer[] = double.infinity;
                start = GC.allocatedInCurrentThread();
                const written = model.sampleInto(buffer, options);
                intoBytes = GC.allocatedInCurrentThread() - start;
                enforce(written == count, "Unexpected sampleInto count");

                start = GC.allocatedInCurrentThread();
                borrowed = Draws(buffer[0 .. written], model.names, shape);
                wrapBytes = GC.allocatedInCurrentThread() - start;
            }
            else
            {
                start = GC.allocatedInCurrentThread();
                fresh = model.sample(options);
                sampleBytes = GC.allocatedInCurrentThread() - start;
            }
        }
        start = GC.allocatedInCurrentThread();
        auto bound = layout.bind(buffer, shape[0], shape[1]);
        const bindBytes = GC.allocatedInCurrentThread() - start;
        enforce(bound.shape == shape && bound.values is buffer && bound.names is layout.names,
            "Unexpected layout binding");
        enforce(fresh.shape == shape && borrowed.shape == shape &&
            borrowed.values is buffer && fresh.values.ptr != buffer.ptr,
            "Unexpected shape or buffer ownership");
        const digest = sha256Of(cast(const(ubyte)[]) fresh.values);
        enforce(digest == sha256Of(cast(const(ubyte)[]) borrowed.values),
            "Fresh and reused draw buffers differ");

        start = GC.allocatedInCurrentThread();
        auto theta = borrowed.posteriorColumn(0, "theta");
        double sum = 0;
        foreach (value; theta) sum += value;
        const readBytes = GC.allocatedInCurrentThread() - start;
        enforce(theta.length == draws && abs(sum / draws - 2.5) < 0.1,
            "Unexpected posterior mean");

        writeln(draws, ",", columns, ",", reuseFirst ? "sampleInto" : "sample", ",", i + 1,
            ",", count * double.sizeof, ",", setupBytes, ",", countBytes, ",", bufferBytes,
            ",", sampleBytes, ",", intoBytes, ",", wrapBytes, ",", bindBytes, ",", readBytes, ",", digest.toHexString);
    }
}

void main(string[] args)
{
    enforce(args.length == 3 || (args.length == 4 && args[3] == "--reuse-first"),
        "Expected normal_model.so wide_model.so [--reuse-first]");
    writeln("draws,columns,first,fit,payload,setup,required_count,buffer,sample,sample_into,wrap,bind,read,sha256");
    foreach (n; [4_000, 40_000, 400_000])
        profile(args[1], n, 8, args.length == 4);
    foreach (width; [128, 1024])
        profile(args[2], 4_000, width, args.length == 4);
}
