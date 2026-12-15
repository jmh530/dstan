import core.time : MonoTime;
import dstan;
import std.exception : enforce;
import std.file : append, copy, dirEntries, exists, getSize, mkdir, SpanMode, timeLastModified, write;
import std.json : JSONValue;
import std.path : absolutePath, buildPath;
import std.stdio : writeln;

private long build(string source, CompileOptions options, out string library)
{
    const start = MonoTime.currTime;
    library = compileModel(source, options);
    return (MonoTime.currTime - start).total!"nsecs";
}

private long openNormal(string library, bool edited = false)
{
    const start = MonoTime.currTime;
    auto model = Model(library, `{"mu":2.5}`, 123);
    const elapsed = (MonoTime.currTime - start).total!"nsecs";
    enforce(model.numFreeParams == 1 && model.names.length == (edited ? 9 : 8) &&
        model.names[7] == "theta" && (!edited || model.names[8] == "copy_theta"),
        "Expected the normal model with one parameter");
    model.close();
    return elapsed;
}

void main(string[] args)
{
    enforce(args.length == 3 || (args.length == 4 && args[3] == "--incremental"),
        "Expected normal.stan, a new output directory and optional --incremental");
    const dir = args[2].absolutePath;
    enforce(!dir.exists, "Use a new output directory for each run");
    mkdir(dir);
    const plain = buildPath(dir, "normal.stan");
    const wrapper = buildPath(dir, "included.stan");
    copy(args[1], plain);
    write(wrapper, "#include normal.stan\n");

    CompileOptions options;
    options.incremental = args.length == 4;
    options.makeArgs = ["-j1"];
    JSONValue report;
    report["directory"] = dir;
    report["incremental"] = options.incremental;
    string library;
    report["fresh_ns"] = build(plain, options, library);
    const stamp = library.timeLastModified;
    long[] unchanged;
    foreach (_; 0 .. 7)
    {
        string path;
        unchanged ~= build(plain, options, path);
        enforce(path == library && path.timeLastModified == stamp,
            "Make rewrote the unchanged plain model");
    }
    report["unchanged_ns"] = unchanged;

    // Open only after all builds at this path. The loader can retain a
    // mapping after close, so later constructors are a separate measurement.
    report["first_open_ns"] = openNormal(library);
    long[] reopened;
    foreach (_; 0 .. 7)
        reopened ~= openNormal(library);
    report["reopen_ns"] = reopened;

    options.stancArgs = ["--include-paths=" ~ dir];
    string included;
    report["include_fresh_ns"] = build(wrapper, options, included);
    const before = included.timeLastModified;
    string rebuilt;
    report["include_repeat_ns"] = build(wrapper, options, rebuilt);
    enforce(rebuilt == included && (options.incremental ?
        rebuilt.timeLastModified == before : rebuilt.timeLastModified > before),
        "Unexpected build behavior for the unchanged include wrapper");
    // Keep the first wrapper unmapped until the last build, since ordinary
    // compilation replaces its library at the same path.
    append(plain, "\ngenerated quantities { real copy_theta = theta; }\n");
    string edited;
    report["include_edit_ns"] = build(wrapper, options, edited);
    enforce((edited != included) == options.incremental, "Unexpected revision path");
    openNormal(edited, true);
    if (options.incremental) openNormal(included);
    ulong bytes;
    foreach (entry; dirEntries(dir, SpanMode.depth))
        if (entry.isFile && entry.name != plain && entry.name != wrapper)
            bytes += entry.getSize;
    report["artifact_bytes"] = bytes;
    writeln(report);
}
