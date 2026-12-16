import core.time : MonoTime;
import dstan;
import std.exception : enforce;
import std.file : append, dirEntries, exists, getSize, mkdir, read, SpanMode,
    thisExePath, timeLastModified, write;
import std.json : JSONValue;
import std.path : absolutePath, buildPath;
import std.process : execute;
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

// Ordinary builds overwrite the wrapper at the same path. A fresh process
// prevents an earlier mapping from hiding the contents of a later build.
private void checkWrapper(string library, bool edited)
{
    auto check = execute([thisExePath(), "--check-wrapper", library, edited ? "edited" : "original"]);
    enforce(check.status == 0, "Wrapper validation failed: " ~ check.output);
}

private ulong artifactBytes(string dir, string plain, string wrapper)
{
    ulong bytes;
    foreach (entry; dirEntries(dir, SpanMode.depth))
        if (entry.isFile && entry.name != plain && entry.name != wrapper)
            bytes += entry.getSize;
    return bytes;
}

void main(string[] args)
{
    if (args.length == 4 && args[1] == "--check-wrapper")
    {
        enforce(args[3] == "original" || args[3] == "edited");
        openNormal(args[2], args[3] == "edited");
        return;
    }
    enforce(args.length == 3 || (args.length == 4 && args[3] == "--incremental"),
        "Expected normal.stan, a new output directory and optional --incremental");
    const dir = args[2].absolutePath;
    enforce(!dir.exists, "Use a new output directory for each run");
    mkdir(dir);
    const plain = buildPath(dir, "normal.stan");
    const wrapper = buildPath(dir, "included.stan");
    const original = read(args[1]);
    write(plain, original);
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
    checkWrapper(included, false);
    string rebuilt;
    report["include_repeat_ns"] = build(wrapper, options, rebuilt);
    enforce(rebuilt == included && (options.incremental ?
        rebuilt.timeLastModified == before : rebuilt.timeLastModified > before),
        "Unexpected build behavior for the unchanged include wrapper");
    checkWrapper(rebuilt, false);
    report["before_edit_bytes"] = artifactBytes(dir, plain, wrapper);

    append(plain, "\ngenerated quantities { real copy_theta = theta; }\n");
    string edited;
    report["include_edit_ns"] = build(wrapper, options, edited);
    enforce((edited != included) == options.incremental, "Unexpected revision path");
    const editStamp = edited.timeLastModified;
    checkWrapper(edited, true);
    report["artifact_bytes"] = artifactBytes(dir, plain, wrapper);

    report["include_edit_repeat_ns"] = build(wrapper, options, rebuilt);
    const repeatStamp = rebuilt.timeLastModified;
    enforce(rebuilt == edited && (options.incremental ?
        repeatStamp == editStamp : repeatStamp > editStamp),
        "Unexpected build behavior for the unchanged edited wrapper");
    checkWrapper(rebuilt, true);

    write(plain, original);
    string reverted;
    report["include_revert_ns"] = build(wrapper, options, reverted);
    enforce(reverted == included && (options.incremental ?
        reverted.timeLastModified == before : reverted.timeLastModified > repeatStamp),
        "Unexpected build behavior after restoring the original include");
    report["after_revert_bytes"] = artifactBytes(dir, plain, wrapper);
    // This is the first wrapper opened in the parent. Time only construction.
    report["include_revert_open_ns"] = openNormal(reverted);
    if (options.incremental)
    {
        enforce(edited.timeLastModified == editStamp, "Revert rewrote the edited library");
        openNormal(edited, true);
    }
    writeln(report);
}
