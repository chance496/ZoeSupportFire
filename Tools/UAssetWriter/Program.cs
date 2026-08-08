using UAssetAPI;
using UAssetAPI.ExportTypes;
using UAssetAPI.Kismet.Bytecode.Expressions;
using UAssetAPI.PropertyTypes.Objects;
using UAssetAPI.UnrealTypes;
using UAssetAPI.Unversioned;

if (args.Length == 7 && args[0] == "set-skeletal-mesh")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    string componentExportName = args[4];
    string meshPackagePath = args[5];
    string meshObjectName = args[6];

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);

    FPackageIndex packageIndex;
    int existingPackage = loadedAsset.Imports.FindIndex(entry =>
        entry.ClassName.ToString() == "Package"
        && entry.ObjectName.ToString() == meshPackagePath
    );
    if (existingPackage >= 0)
    {
        packageIndex = FPackageIndex.FromRawIndex(-existingPackage - 1);
    }
    else
    {
        packageIndex = FPackageIndex.FromRawIndex(-loadedAsset.Imports.Count - 1);
        loadedAsset.Imports.Add(
            new Import(
                "/Script/CoreUObject",
                "Package",
                FPackageIndex.FromRawIndex(0),
                meshPackagePath,
                false,
                loadedAsset
            )
        );
    }

    FPackageIndex meshIndex;
    int existingMesh = loadedAsset.Imports.FindIndex(entry =>
        entry.ClassName.ToString() == "SkeletalMesh"
        && entry.ObjectName.ToString() == meshObjectName
        && entry.OuterIndex.Index == packageIndex.Index
    );
    if (existingMesh >= 0)
    {
        meshIndex = FPackageIndex.FromRawIndex(-existingMesh - 1);
    }
    else
    {
        meshIndex = FPackageIndex.FromRawIndex(-loadedAsset.Imports.Count - 1);
        loadedAsset.Imports.Add(
            new Import(
                "/Script/Engine",
                "SkeletalMesh",
                packageIndex,
                meshObjectName,
                false,
                loadedAsset
            )
        );
    }

    NormalExport componentExport = loadedAsset.Exports
        .OfType<NormalExport>()
        .First(entry => entry.ObjectName.ToString() == componentExportName);

    componentExport.Data.RemoveAll(entry =>
        entry.Name.ToString() is "SkeletalMesh" or "SkinnedAsset"
    );
    componentExport.Data.Add(
        new ObjectPropertyData(new FName(loadedAsset, "SkeletalMesh"))
        {
            Value = meshIndex,
        }
    );
    componentExport.Data.Add(
        new ObjectPropertyData(new FName(loadedAsset, "SkinnedAsset"))
        {
            Value = meshIndex,
        }
    );
    if (!componentExport.CreateBeforeSerializationDependencies.Any(entry => entry.Index == meshIndex.Index))
    {
        componentExport.CreateBeforeSerializationDependencies.Add(meshIndex);
    }

    loadedAsset.Write(outputPath);
    Console.WriteLine(
        $"Set {componentExportName} to {meshPackagePath}.{meshObjectName} and wrote {outputPath}"
    );
    return 0;
}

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
    Console.Error.WriteLine(
        "   or: UAssetWriter set-skeletal-mesh <input.uasset> <mappings.usmap> <output.uasset> <component-export> <mesh-package> <mesh-object>"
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
