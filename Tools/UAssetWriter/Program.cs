using UAssetAPI;
using UAssetAPI.UnrealTypes;
using UAssetAPI.Unversioned;

if (args.Length == 4 && args[0] == "dump")
{
    Usmap mappings = new(args[2]);
    UAsset loadedAsset = new(args[1], EngineVersion.VER_UE5_1, mappings);
    File.WriteAllText(args[3], loadedAsset.SerializeJson(true));
    Console.WriteLine($"Dumped {args[1]} to {args[3]}");
    return 0;
}

if (args.Length == 3 && args[0] == "validate")
{
    Usmap mappings = new(args[2]);
    UAsset validatedAsset = new(args[1], EngineVersion.VER_UE5_1, mappings);
    string[] expectedExports =
    [
        "PalPartnerSkillParameter_GEN_VARIABLE",
        "SCS_Node_2",
        "SimpleConstructionScript_0",
    ];
    foreach (string expectedExport in expectedExports)
    {
        if (
            !validatedAsset.Exports.Any(
                entry => entry.ObjectName.ToString() == expectedExport
            )
        )
        {
            throw new InvalidDataException($"Missing expected export {expectedExport}");
        }
    }
    Console.WriteLine(
        $"Validated {args[1]}: {validatedAsset.Imports.Count} imports, {validatedAsset.Exports.Count} exports"
    );
    return 0;
}

if (args.Length == 3 && args[0] == "validate-generic")
{
    Usmap mappings = new(args[2]);
    UAsset validatedAsset = new(args[1], EngineVersion.VER_UE5_1, mappings);
    Console.WriteLine(
        $"Validated {args[1]}: {validatedAsset.Imports.Count} imports, {validatedAsset.Exports.Count} exports"
    );
    return 0;
}

if (args.Length != 3)
{
    Console.Error.WriteLine(
        "Usage: UAssetWriter <input.json> <output.uasset> <mappings.usmap>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter validate <input.uasset> <mappings.usmap>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter validate-generic <input.uasset> <mappings.usmap>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter dump <input.uasset> <mappings.usmap> <output.json>"
    );
    return 2;
}

using FileStream source = File.OpenRead(args[0]);
UAsset asset = UAsset.DeserializeJson(source);
asset.Mappings = new Usmap(args[2]);
asset.FilePath = args[0];
asset.Write(args[1]);

Console.WriteLine($"Wrote {args[1]}");
return 0;
