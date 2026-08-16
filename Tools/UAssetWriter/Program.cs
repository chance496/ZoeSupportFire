using UAssetAPI;
using UAssetAPI.ExportTypes;
using UAssetAPI.Kismet.Bytecode.Expressions;
using UAssetAPI.Kismet.Bytecode;
using UAssetAPI.PropertyTypes.Objects;
using UAssetAPI.UnrealTypes;
using UAssetAPI.Unversioned;

if (args.Length == 5 && args[0] == "export-json")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    EngineVersion engineVersion = Enum.Parse<EngineVersion>(args[4]);

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, engineVersion, mappings);
    File.WriteAllText(outputPath, loadedAsset.SerializeJson(), new System.Text.UTF8Encoding(false));
    Console.WriteLine($"Exported {inputPath} to {outputPath}");
    return 0;
}

if (args.Length == 4 && args[0] == "dump-calls")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    EngineVersion engineVersion = Enum.Parse<EngineVersion>(args[3]);

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, engineVersion, mappings);

    string Resolve(FPackageIndex index)
    {
        if (index == null || index.IsNull())
        {
            return "<null>";
        }
        if (index.IsImport())
        {
            Import import = index.ToImport(loadedAsset);
            return import == null ? $"import:{index.Index}" : import.ObjectName.ToString();
        }
        Export export = index.ToExport(loadedAsset);
        return export == null ? $"export:{index.Index}" : export.ObjectName.ToString();
    }

    void Walk(KismetExpression expression, string functionName, string path)
    {
        if (expression is EX_FinalFunction finalFunction)
        {
            Console.WriteLine(
                $"{functionName}|{path}|{expression.GetType().Name}|{Resolve(finalFunction.StackNode)}"
            );
        }

        Type expressionType = expression.GetType();
        foreach (System.Reflection.FieldInfo field in expressionType.GetFields(
            System.Reflection.BindingFlags.Instance
                | System.Reflection.BindingFlags.Public
                | System.Reflection.BindingFlags.NonPublic
        ))
        {
            object? value = field.GetValue(expression);
            if (value is KismetExpression child)
            {
                Walk(child, functionName, path + "." + field.Name);
            }
            else if (value is IEnumerable<KismetExpression> children)
            {
                int index = 0;
                foreach (KismetExpression item in children)
                {
                    Walk(item, functionName, path + "." + field.Name + $"[{index++}]");
                }
            }
        }
    }

    foreach (FunctionExport function in loadedAsset.Exports.OfType<FunctionExport>())
    {
        if (function.ScriptBytecode == null)
        {
            continue;
        }
        for (int index = 0; index < function.ScriptBytecode.Length; index++)
        {
            Walk(function.ScriptBytecode[index], function.ObjectName.ToString(), $"[{index}]");
        }
    }
    return 0;
}

if (args.Length == 8 && args[0] == "clone-waza-explosion")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    string sourcePackage = args[4];
    string destinationPackage = args[5];
    string sourceAssetName = args[6];
    string destinationAssetName = args[7];

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);

    Dictionary<string, string> replacements = new()
    {
        [sourcePackage] = destinationPackage,
        [$"{sourceAssetName}_C"] = $"{destinationAssetName}_C",
        [$"Default__{sourceAssetName}_C"] = $"Default__{destinationAssetName}_C",
        [$"ExecuteUbergraph_{sourceAssetName}"] =
            $"ExecuteUbergraph_{destinationAssetName}",
    };

    IReadOnlyList<FString> names = loadedAsset.GetNameMapIndexList();
    Dictionary<string, int> replacementCounts = replacements.Keys.ToDictionary(
        key => key,
        _ => 0
    );
    for (int index = 0; index < names.Count; index++)
    {
        string currentName = names[index].Value;
        if (!replacements.TryGetValue(currentName, out string? replacement))
        {
            continue;
        }
        loadedAsset.SetNameReference(index, new FString(replacement));
        replacementCounts[currentName]++;
    }
    foreach ((string original, int count) in replacementCounts)
    {
        if (count != 1)
        {
            throw new InvalidDataException(
                $"Expected one name-map entry for {original}, found {count}"
            );
        }
    }

    if (loadedAsset.FolderName?.Value != sourcePackage)
    {
        throw new InvalidDataException(
            $"Unexpected source folder: {loadedAsset.FolderName?.Value}"
        );
    }
    loadedAsset.FolderName = new FString(destinationPackage);

    FunctionExport attackTypeFunction = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "GetWeaponAttackType");
    EX_ByteConst[] attackTypeConstants = attackTypeFunction.ScriptBytecode
        .OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_ByteConst>()
        .ToArray();
    if (attackTypeConstants.Length != 1 || attackTypeConstants[0].Value != 1)
    {
        throw new InvalidDataException(
            "Source GetWeaponAttackType must contain exactly one Weapon(1) "
            + $"constant; found [{string.Join(',', attackTypeConstants.Select(entry => entry.Value))}]"
        );
    }
    attackTypeConstants[0].Value = 0;

    loadedAsset.Write(outputPath);
    Console.WriteLine(
        $"Cloned {sourcePackage} to {destinationPackage} with AttackType=Waza(0)"
    );
    return 0;
}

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
    Console.Error.WriteLine(
        "   or: UAssetWriter clone-waza-explosion <input.uasset> <mappings.usmap> <output.uasset> <source-package> <destination-package> <source-name> <destination-name>"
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
