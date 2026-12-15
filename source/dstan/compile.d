/// Compile Stan source with the installed TinyStan Makefile.
module dstan.compile;

import std.file;
import std.path;
import std.process : Config, ProcessException, environment, execute;
import std.string : join, replace, splitLines;
import std.algorithm : canFind;

/// Options for building a model with the pinned TinyStan release.
struct CompileOptions
{
    string root;            /// TinyStan root, defaulting to TINYSTAN or the user's versioned cache.
    string make;            /// Make executable, defaulting to MAKE or make.
    string[] makeArgs;      /// Individual arguments to GNU Make.
    string[] stancArgs;     /// Explicit stanc flags replace Make's STANCFLAGS; empty inherits upstream settings.
    bool incremental;       /// Opt in to revision-specific builds under .dstan (default: false).
}

private string installationRoot(string configured)
{
    if (configured.length) return configured;
    auto installed = environment.get("TINYSTAN", "");
    if (installed.length) return installed;
    version (Windows)
    {
        auto home = environment.get("USERPROFILE", "");
        if (!home.length) throw new Exception("Set TINYSTAN or CompileOptions.root; USERPROFILE is unavailable.");
    }
    else auto home = "~".expandTilde;
    return buildPath(home, ".tinystan", "tinystan-0.3.3");
}

version (Windows) unittest
{
    auto saved = environment.get("TINYSTAN", null);
    scope(exit) if (saved is null) environment.remove("TINYSTAN"); else environment["TINYSTAN"] = saved;
    environment.remove("TINYSTAN");
    assert(installationRoot("") == buildPath(environment["USERPROFILE"], ".tinystan", "tinystan-0.3.3"));
    environment["TINYSTAN"] = "from-env";
    assert(installationRoot("") == "from-env");
    assert(installationRoot("explicit") == "explicit");
}

/**
Compile a Stan model beside its source. Models with possible includes are retranslated on each call.
With incremental builds, stanc runs every time. Matching generated C++ and build settings
allow reuse of a completed library. This mode requires GNU Make 4 or newer, a writable
TinyStan installation and a stable native toolchain. Use a fresh cache after replacing
external headers or build tools in place.
Params:
    source = Readable .stan source file with a whitespace-free build path. With ordinary
        builds, use a fresh basename or directory for each revision loaded in one process.
    options = Installation and build settings. Set incremental to keep separate revisions
        for one source path. Leave it false for TinyStan's usual timestamp-based builds.
Returns: Absolute path to the model-specific shared library. Incremental builds return
    a path under .dstan beside the source. Keep that directory while using its libraries.
Throws: Exception on invalid paths, an unsupported installation, a cache I/O error or
    build failure. Use ordinary builds for models requiring a custom C++ header.
*/
string compileModel(string source, CompileOptions options = CompileOptions.init)
{
    import std.ascii : isWhite;
    source = source.absolutePath.buildNormalizedPath;
    if (source.extension != ".stan" || !source.exists || !source.isFile)
        throw new Exception("Expected a readable .stan file: " ~ source);
    if (source.canFind!isWhite)
        throw new Exception("TinyStan 0.3.3 needs a model build path without whitespace: " ~ source);
    auto root = installationRoot(options.root).absolutePath;
    auto header = buildPath(root, "src", "version.hpp");
    if (!buildPath(root, "Makefile").exists || !header.exists)
        throw new Exception("Expected Makefile and src/version.hpp at " ~ root ~
            ". Extract the complete TinyStan 0.3.3 release and set TINYSTAN or CompileOptions.root.");
    auto lines = header.readText.splitLines;
    foreach (line; ["#define TINYSTAN_MAJOR 0", "#define TINYSTAN_MINOR 3", "#define TINYSTAN_PATCH 3"])
        if (!lines.canFind(line)) throw new Exception("Expected TinyStan 0.3.3 at " ~ root);
    auto output = source.stripExtension ~ "_model.so";
    auto make = options.make.length ? options.make : environment.get("MAKE", "make");
    auto args = [make] ~ options.makeArgs;
    if (options.stancArgs.length)
        args ~= "STANCFLAGS=" ~ (["--include-paths=."] ~ options.stancArgs).join(" ");
    version (Windows) source = source.replace("\\", "/");
    // The pinned Makefile tracks the source but omits transitive Stan includes.
    // A '#' also matches comments, where an occasional extra rebuild is harmless.
    if (options.incremental || source.readText.canFind('#'))
    {
        if (!options.incremental) args ~= "--what-if=" ~ source;
        // Add the original default to the translation rule while inheriting
        // make/local flags (including additional include directories).
        if (!options.stancArgs.length)
            args ~= "--eval=%.hpp: STANCFLAGS += --include-paths=.";
    }
    if (options.incremental) return incrementalBuild(source, root, args);
    args ~= source.stripExtension ~ "_model.so";
    runMake(root, args, output);
    return output;
}

private void runMake(string root, string[] args, string output)
{
    try
    {
        auto run = execute(args, null, Config.none, size_t.max, root);
        if (run.status || !output.exists)
        {
            import std.format : format;
            throw new Exception(format("TinyStan build in %s exited %s\n%(%s %)\n%s", root, run.status, args, run.output));
        }
    }
    catch (ProcessException e)
        throw new ProcessException("Could not run GNU Make '" ~ args[0] ~ "' in " ~ root ~
            ". Check CompileOptions.make or MAKE. " ~ e.msg, e);
}

// Keep the original source path for stanc diagnostics. Let TinyStan's own
// rules compile and link the resulting header. An explicit object target
// keeps Make from discarding the object as an intermediate file.
private enum incrementalRules = q"MAKE
ifneq ($(strip $(USER_HEADER)),)
$(error Use ordinary compilation for models with a custom C++ header)
endif
# Use TinyStan's target patterns so private flags see the same stem ($*)
# in each probe recipe as in the corresponding native build recipe.
ifeq ($(DSTAN_PROBE),1)
$(DSTAN_BASE).hpp: %.hpp: $(DSTAN_SOURCE) $(STANC)
	$(file >$(DSTAN_BASE).flags,$(STANC) $(STANCFLAGS))
	$(file >$(DSTAN_BASE).inputs,$(STANC))
	$(STANC) $(STANCFLAGS) --o=$@ $<

$(DSTAN_BASE).o: %.o: %.hpp $(PRECOMPILED_MODEL_HEADER)
	$(file >>$(DSTAN_BASE).flags,$(COMPILE.cpp) $(PRECOMPILED_HEADER_INCLUDE) $(USER_INCLUDE))
	$(file >>$(DSTAN_BASE).inputs,$(PRECOMPILED_MODEL_HEADER))
	$(CXX) --version > $(DSTAN_BASE).compiler
	$(CXX) -dumpmachine >> $(DSTAN_BASE).compiler

$(DSTAN_BASE)_model.so: %_model.so: %.o $(TINYSTAN_O) $(SUNDIALS_TARGETS) $(MPI_TARGETS) $(TBB_TARGETS)
	$(file >>$(DSTAN_BASE).flags,$(LINK.cpp) $(LDLIBS))
	$(file >>$(DSTAN_BASE).inputs,$(TINYSTAN_O) $(SUNDIALS_TARGETS) $(MPI_TARGETS) $(TBB_TARGETS))
	$(CXX) --version >> $(DSTAN_BASE).compiler
	$(CXX) -dumpmachine >> $(DSTAN_BASE).compiler
else
$(DSTAN_BASE).o: $(DSTAN_BASE).hpp
endif
MAKE";

private string revisionKey(string source, string root, string[] args, string base)
{
    import std.digest : toHexString;
    import std.digest.sha : SHA256;
    import std.string : split;
    import std.conv : to;
    SHA256 digest;
    digest.start();
    void add(const(void)[] bytes)
    {
        auto length = bytes.length;
        digest.put((cast(const(ubyte)*) &length)[0 .. length.sizeof]);
        digest.put(cast(const(ubyte)[]) bytes);
    }
    add(incrementalRules);
    add(source);
    add(root);
    foreach (arg; args) add(arg);
    foreach (name; ["PATH", "MAKEFLAGS", "CPATH", "CPLUS_INCLUDE_PATH", "LIBRARY_PATH",
                    "SDKROOT", "MACOSX_DEPLOYMENT_TARGET"])
        add(environment.get(name, ""));
    add(read(buildPath(root, "Makefile")));
    foreach (suffix; [".hpp", ".flags", ".compiler", ".inputs"])
        add(read(base ~ suffix));
    foreach (input; readText(base ~ ".inputs").split)
    {
        auto path = input.absolutePath(root);
        add(path.getSize.to!string);
        add(path.timeLastModified.stdTime.to!string);
    }
    return digest.finish().toHexString.idup;
}

unittest
{
    import std.uuid : randomUUID;
    auto root = buildPath(tempDir, "dstan-key-" ~ randomUUID().toString);
    mkdir(root);
    scope(exit) rmdirRecurse(root);
    auto base = buildPath(root, "fit");
    auto source = base ~ ".stan";
    write(buildPath(root, "Makefile"), "rules");
    write(buildPath(root, "runtime.o"), "runtime");
    write(base ~ ".inputs", "runtime.o\n");
    write(base ~ ".compiler", "compiler and target");
    write(base ~ ".flags", "flags");
    write(base ~ ".hpp", "translated");
    auto args = ["make", "ab", "c"];
    auto key = revisionKey(source, root, args, base);
    assert(key == revisionKey(source, root, args, base));
    assert(key != revisionKey(source, root, ["make", "a", "bc"], base));
    foreach (file; [base ~ ".hpp", base ~ ".compiler", base ~ ".flags",
                    buildPath(root, "Makefile"), buildPath(root, "runtime.o")])
    {
        auto original = read(file);
        write(file, "changed contents");
        assert(key != revisionKey(source, root, args, base));
        write(file, original);
    }
}

private string incrementalBuild(string source, string root, string[] args)
{
    import std.stdio : File;
    import std.algorithm : any;
    import std.uuid : randomUUID;
    import std.string : startsWith;

    // POSIX record locks are process-wide. Serialize threads too, and lock
    // the installation because different models share native prerequisites.
    synchronized
    {
        auto lock = File(buildPath(root, ".dstan.lock"), "a+b");
        lock.lock();
        scope(exit) lock.close();

        auto cache = buildPath(source.dirName, ".dstan");
        if (!cache.exists) mkdir(cache);
        auto stage = buildPath(cache, randomUUID().toString);
        mkdir(stage);
        bool published;
        scope(exit) if (!published) rmdirRecurse(stage);

        const stem = source.baseName.stripExtension;
        auto base = buildPath(stage, stem);
        version (Windows) base = base.replace("\\", "/");
        auto driver = base ~ ".mk";
        write(driver, incrementalRules);
        auto command = args.dup;
        if (!args.any!(arg => arg.startsWith("-f", "--file", "--makefile")))
            command ~= ["-f", "Makefile"];
        command ~= ["-f", driver, "DSTAN_SOURCE=" ~ source, "DSTAN_BASE=" ~ base];
        auto output = base ~ "_model.so";
        runMake(root, command ~ ["DSTAN_PROBE=1", output], base ~ ".hpp");
        if (!exists(base ~ ".flags"))
            throw new Exception("Incremental compilation requires GNU Make 4 or newer");

        auto entry = buildPath(cache, revisionKey(source, root, args, base));
        auto library = buildPath(entry, stem ~ "_model.so");
        if (entry.exists)
        {
            if (library.exists && library.isFile && library.getSize) return library;
            throw new Exception("Incomplete incremental build at " ~ entry);
        }

        runMake(root, command ~ ["DSTAN_PROBE=0", "--old-file=" ~ base ~ ".hpp", output], output);
        if (!output.getSize) throw new Exception("Empty TinyStan model library");
        foreach (suffix; [".mk", ".flags", ".compiler", ".inputs"])
            remove(base ~ suffix);
        // Both paths share a parent. Only a successful, complete build
        // becomes visible at the revision path, even after interruption.
        rename(stage, entry);
        published = true;
        return library;
    }
}

unittest
{
    import std.exception : collectExceptionMsg;
    import std.uuid : randomUUID;
    auto spaced = buildPath(tempDir, "dstan model " ~ randomUUID().toString ~ ".stan");
    write(spaced, "parameters { real x; }");
    scope(exit) remove(spaced);
    assert(collectExceptionMsg(compileModel(spaced)).canFind("model build path without whitespace"));
}
