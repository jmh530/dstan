/// Encode native D data and constrained parameter values for TinyStan.
module dstan.input;

import std.array : Appender, appender;
import std.traits : FieldNameTuple, KeyType, Unqual, isArray, isAssociativeArray, isIntegral;

/**
Encode an in-memory Stan JSON object for model data, initialization or a constrained mode.
Params:
    T = A struct with public, nonoverlapping instance fields or an associative array keyed by string.
    input = Named values. Each value may be an integer fitting a Stan int, a bool (0 or 1),
        a finite float or double, or a rectangular static or dynamic array of these values.
        Supply matrices as arrays of rows. Keys must be valid UTF-8 without embedded NUL.
Returns: A UTF-8 JSON object string independent of the input storage. An empty object is "{}".
    Object member order is insignificant. Empty array dimensions are represented by JSON arrays.
Throws: Exception for malformed keys, out-of-range integers, nonfinite numbers or ragged arrays.
*/
string toStanJson(T)(auto ref const T input) @safe
    if (is(T == struct) || (isAssociativeArray!T && is(Unqual!(KeyType!T) == string)))
{
    import std.algorithm.searching : canFind;
    import std.json : JSONValue;
    import std.utf : validate;

    auto json = appender!string;
    json.put('{');
    bool first = true;
    void writeMember(V)(string name, ref const V value) @safe
    {
        if (name.canFind('\0')) throw new Exception("Stan input name contains a NUL byte");
        validate(name);
        if (!first) json.put(',');
        first = false;
        JSONValue(name).toString(json);
        json.put(':');
        size_t[arrayRank!V] dimensions = size_t.max;
        writeValue(json, value, dimensions[], name);
    }

    static if (is(T == struct))
    {
        static foreach (i, name; FieldNameTuple!T)
        {
            static assert(__traits(getVisibility, T.tupleof[i]) == "public",
                "Stan input fields must be public: " ~ name);
            static if (i > 0)
                static assert(T.tupleof[i].offsetof >= T.tupleof[i-1].offsetof + T.tupleof[i-1].sizeof,
                    "Stan input fields must not overlap: " ~ name);
            writeMember(name, input.tupleof[i]);
        }
    }
    else
        foreach (name, ref value; input) writeMember(name, value);
    json.put('}');
    return json.data;
}
///
@safe unittest
{
    struct Data { int n; double[] y; }
    assert(toStanJson(Data(2, [0.5, 1.25])) == `{"n":2,"y":[0.5,1.25]}`);
    assert(toStanJson(["theta": -1]) == `{"theta":-1}`);
}

@safe unittest
{
    static string encodeLocalArray() @safe
    {
        struct Data { const(double)[] x; }
        double[2] x = [2, 3];
        return toStanJson(Data(x[]));
    }
    assert(encodeLocalArray() == `{"x":[2.0,3.0]}`);
}

@safe unittest
{
    import std.json : parseJSON;
    struct Data
    {
        double[3][2] grid;
        bool[] flags;
        int[0] empty;
        static int ignored;
    }
    immutable data = Data([[1, 2, 3], [4, 5, 6]], [true, false]);
    auto obj = parseJSON(toStanJson(data));
    assert(obj.objectNoRef.length == 3);
    assert(obj["grid"].arrayNoRef.length == 2 && obj["grid"][1].arrayNoRef.length == 3);
    assert(obj["grid"][0][2].floating == 3 && obj["grid"][1][0].floating == 4);
    assert(obj["flags"][0].integer == 1 && obj["flags"][1].integer == 0);
    assert(obj["empty"].arrayNoRef.length == 0);

    struct Empty {}
    int[string] emptyMap;
    assert(toStanJson(Empty()) == "{}" && toStanJson(emptyMap) == "{}");
    const string key = "line\n\"slash\\\x1c\u00e9";
    auto encoded = toStanJson([key: [int.min, int.max]]);
    assert(parseJSON(encoded)[key][0].integer == int.min);
    assert(parseJSON(encoded)[key][1].integer == int.max);
    import std.algorithm.searching : canFind;
    assert(!encoded.canFind('\x1c'));
}

@safe unittest
{
    import std.json : parseJSON;
    import std.math : isIdentical;
    float value = 0.1f;
    assert(toStanJson(["x": value]) == toStanJson(["x": cast(double) value]));
    foreach (n; [-0.0, 1.0 + double.epsilon])
        assert(isIdentical(parseJSON(toStanJson(["x": n]))["x"].floating, n));
}

@safe unittest
{
    import std.exception : assertThrown;
    foreach (v; [double.nan, double.infinity, -double.infinity])
        assertThrown(toStanJson(["x": [v]]));
    assertThrown(toStanJson(["n": cast(long) int.min - 1]));
    assertThrown(toStanJson(["n": cast(ulong) int.max + 1]));
    assertThrown(toStanJson(["x\0y": 1]));
    assertThrown(toStanJson(["\xff": 1]));
    int[][][] ragged = [[[1], [2]], [[3, 4], [5, 6]]];
    assertThrown(toStanJson(["x": ragged]));
    int[][] mixedEmpty = [[], [1]];
    assertThrown(toStanJson(["x": mixedEmpty]));
    int[][] allEmpty = [[], []];
    assert(toStanJson(["x": allEmpty]) == `{"x":[[],[]]}`);

    struct PrivateField { private int x; }
    struct Overlap { union { int x; float y; } }
    static assert(!__traits(compiles, toStanJson(PrivateField())));
    static assert(!__traits(compiles, toStanJson(Overlap())));
    static assert(!__traits(compiles, toStanJson(["x": "some text"])));
    static assert(!__traits(compiles, toStanJson([3: 1])));
    static assert(!__traits(compiles, toStanJson([1, 2])));
}

private template arrayRank(T)
{
    static if (isArray!T)
        enum arrayRank = 1 + arrayRank!(typeof(T.init[0]));
    else
        enum arrayRank = 0;
}

private void writeValue(T)(ref Appender!string json, ref const T value, size_t[] dimensions, string name) @safe
{
    import std.conv : to, toChars;
    import std.json : JSONValue;
    import std.math : isFinite;

    static if (isArray!T)
    {
        if (dimensions[0] == size_t.max) dimensions[0] = value.length;
        else if (dimensions[0] != value.length)
            throw new Exception("Ragged array in Stan input: " ~ name);
        json.put('[');
        foreach (i, ref element; value)
        {
            if (i) json.put(',');
            writeValue(json, element, dimensions[1 .. $], name);
        }
        json.put(']');
    }
    else static if (is(Unqual!T == bool))
        json.put(value ? '1' : '0');
    else static if (isIntegral!T && !is(T == enum))
        json.put(to!int(value).toChars);
    else static if (is(Unqual!T == float) || is(Unqual!T == double))
    {
        if (!isFinite(value)) throw new Exception("Nonfinite number in Stan input: " ~ name);
        JSONValue(cast(double) value).toString(json);
    }
    else
        static assert(false, "Unsupported Stan input value type: " ~ T.stringof);
}
