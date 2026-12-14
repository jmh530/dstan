import core.time : MonoTime;
import dstan;
import std.exception : enforce;
import std.file : copy, exists, mkdir, timeLastModified, write;
import std.json : JSONValue;
import std.path : absolutePath, buildPath;
import std.stdio : writeln;

private long build(string source, CompileOptions options, out string library)
{
    const start = MonoTime.currTime;
    library = compileModel(source, options);
    return (MonoTime.currTime - start).total!"nsecs";
}

private long openNormal(string library)
{
    const start = MonoTime.currTime;
    auto model = Model(library, `{"mu":2.5}`, 123);
    const elapsed = (MonoTime.currTime - start).total!"nsecs";
    enforce(model.numFreeParams == 1 && model.names.length == 8 && model.names[$ - 1] == "theta",
        "Expected the normal model with one parameter");
    model.close();
    return elapsed;
}

void main(string[] args)
{
    enforce(args.length == 3, "Expected normal.stan and a new output directory");
    const dir = args[2].absolutePath;
    enforce(!dir.exists, "Use a new output directory for each run");
    mkdir(dir);
    const plain = buildPath(dir, "normal.stan");
    const wrapper = buildPath(dir, "included.stan");
    copy(args[1], plain);
    write(wrapper, "#include normal.stan\n");

    CompileOptions options;
    options.makeArgs = ["-j1"];
    JSONValue report;
    report["directory"] = dir;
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
    enforce(rebuilt == included && rebuilt.timeLastModified > before,
        "Expected a new library for the unchanged include wrapper");
    openNormal(rebuilt);
    writeln(report);
}
