using System.Collections;
using System.Reflection;
using UAssetAPI;
using UAssetAPI.ExportTypes;
using UAssetAPI.PropertyTypes.Objects;
using UAssetAPI.PropertyTypes.Structs;
using UAssetAPI.UnrealTypes;
using UAssetAPI.Unversioned;

/// <summary>
/// Cooked assets normally store a property as its index in the native class.
/// A game update that adds one field to a parent class shifts every later
/// index, and the asset then crashes the game while it loads. That broke the
/// mod on Palworld 1.0.4 and again on 1.1. Name-tagged storage keeps property
/// names instead, so new native fields cannot shift it.
/// </summary>
internal static class GameLayout
{
    private const EngineVersion Engine = EngineVersion.VER_UE5_1;
    private const string GameModule = "/Script/Pal";
    private const string ModContent = "/Game/Mods/ZoeSupportFire/";

    /// <summary>
    /// Every asset must load on the current game: nothing derived from a game
    /// class may use index storage, and every referenced package must exist.
    /// </summary>
    public static int Check(string mappingsPath, string assetsRoot, string gameListPath)
    {
        Usmap mappings = new(mappingsPath);
        HashSet<string> gamePackages = new(StringComparer.OrdinalIgnoreCase);
        foreach (string line in File.ReadLines(gameListPath))
        {
            if (line.StartsWith("Pal/Content/", StringComparison.Ordinal)
                && Path.GetExtension(line) is ".uasset" or ".umap")
            {
                gamePackages.Add("/Game/" + Path.ChangeExtension(line, null)["Pal/Content/".Length..]);
            }
        }
        if (gamePackages.Count < 1000)
        {
            throw new InvalidDataException($"Game file list is incomplete: {gamePackages.Count} packages");
        }

        string root = Path.GetFullPath(assetsRoot);
        string[] files = Directory.GetFiles(root, "*.uasset", SearchOption.AllDirectories);
        HashSet<string> modPackages = new(
            files.Select(file => PackageName(root, file)),
            StringComparer.OrdinalIgnoreCase
        );
        List<string> failures = [];
        HashSet<string> referenced = new(StringComparer.OrdinalIgnoreCase);
        int tagged = 0;
        foreach (string file in files)
        {
            UAsset asset = new(file, Engine, mappings);
            string name = PackageName(root, file);
            foreach (Import import in asset.Imports)
            {
                string objectName = import.ObjectName.ToString();
                if (import.ClassName.ToString() == "Package")
                {
                    if (objectName.StartsWith("/Game/", StringComparison.Ordinal)
                        && !modPackages.Contains(objectName))
                    {
                        if (objectName.StartsWith(ModContent, StringComparison.OrdinalIgnoreCase))
                        {
                            // Retired mod class in dead bytecode. A game patch
                            // cannot cause this; the PAK allowlist covers it.
                            Console.WriteLine($"GAME_LAYOUT NOTE unpackaged_mod_reference asset={name} package={objectName}");
                            continue;
                        }
                        referenced.Add(objectName);
                        if (!gamePackages.Contains(objectName))
                        {
                            failures.Add($"missing_package asset={name} package={objectName}");
                        }
                    }
                }
                else if (import.ClassName.ToString() is "Class" or "ScriptStruct"
                    && OuterName(asset, import) == GameModule
                    && !mappings.Schemas.ContainsKey(objectName))
                {
                    failures.Add($"missing_native_type asset={name} type={objectName}");
                }
            }
            if (!asset.HasUnversionedProperties)
            {
                tagged++;
                continue;
            }
            foreach (Export export in asset.Exports)
            {
                string? owner = export.ClassIndex.IsImport()
                    ? OuterName(asset, export.ClassIndex.ToImport(asset))
                    : null;
                // Engine modules do not change with a game patch, and a class
                // generated in this asset is judged by its parent below. Any
                // other class may only be indexed when it stores no property.
                bool stable = export.ClassIndex.IsExport()
                    || (owner != null && owner.StartsWith("/Script/", StringComparison.Ordinal)
                        && owner != GameModule);
                bool empty = export is NormalExport { Data.Count: 0 }
                    || (export is RawExport raw && raw.Data.Length <= 7);
                if (export is RawExport && !empty)
                {
                    failures.Add($"unreadable_export asset={name} export={export.ObjectName}");
                }
                else if (!stable && !empty && export is not StructExport)
                {
                    failures.Add($"index_based_game_class asset={name} export={export.ObjectName}");
                }
                else if (export is ClassExport generated && ParentIsGameClass(asset, generated))
                {
                    failures.Add($"index_based_game_parent asset={name} class={export.ObjectName}");
                }
            }
        }
        foreach (string failure in failures)
        {
            Console.WriteLine("GAME_LAYOUT FAIL " + failure);
        }
        if (failures.Count > 0)
        {
            return 1;
        }
        Console.WriteLine(
            $"GAME_LAYOUT PASS assets={files.Length} name_tagged={tagged} "
                + $"engine_only={files.Length - tagged} game_packages={referenced.Count}"
        );
        return 0;
    }

    /// <summary>Changes a package path inside the name map, and nothing else.</summary>
    public static int RenameReference(
        string input, string mappingsPath, string output, string from, string to)
    {
        UAsset asset = new(input, Engine, new Usmap(mappingsPath));
        int renamed = 0;
        for (int index = 0; index < asset.GetNameMapIndexList().Count; index++)
        {
            FString name = asset.GetNameMapIndexList()[index];
            if (name.Value.Contains(from, StringComparison.Ordinal))
            {
                asset.SetNameReference(index, new FString(name.Value.Replace(from, to), name.Encoding));
                renamed++;
            }
        }
        asset.Write(output);
        Console.WriteLine($"Renamed {renamed} name(s) and wrote {output}");
        return renamed > 0 ? 0 : 1;
    }

    /// <summary>
    /// Rewrites index storage as name-tagged storage. The mapping must match
    /// the game version the asset was cooked for; parentsRoot holds the game
    /// Blueprints it derives from.
    /// </summary>
    public static int TagProperties(
        string input, string mappingsPath, string parentsRoot, string output)
    {
        Usmap mappings = new(mappingsPath);
        // Loading a parent Blueprint adds its schema to the mapping. The second
        // pass resolves parents that were read before their own parent.
        for (int pass = 0; pass < 2; pass++)
        {
            foreach (string parent in Directory.EnumerateFiles(parentsRoot, "*.uasset", SearchOption.AllDirectories))
            {
                try { _ = new UAsset(parent, Engine, mappings); }
                catch (Exception) when (pass == 0) { }
            }
        }
        UAsset asset = new(input, Engine, mappings);
        if (asset.Exports.Any(export => export is RawExport))
        {
            throw new InvalidDataException("An export cannot be read with this mapping.");
        }
        NormalExport[] exports = asset.Exports.OfType<NormalExport>().ToArray();
        List<string> before = Values(asset);
        asset.AddNameReference(new FString("None"));
        foreach (NormalExport export in exports)
        {
            ResolveNames(export.Data, asset, new HashSet<object>(ReferenceEqualityComparer.Instance));
            foreach (PropertyData property in export.Data)
            {
                AddTypeNames(property, asset);
            }
        }
        asset.PackageFlags &= ~EPackageFlags.PKG_UnversionedProperties;
        asset.Write(output);

        // Tagged data must be readable without any mapping at all.
        UAsset written = new(output, Engine, (Usmap?)null);
        List<string> after = Values(written);
        if (written.Exports.Any(export => export is RawExport) || !before.SequenceEqual(after))
        {
            foreach ((string old, string now) in before.Zip(after).Where(pair => pair.First != pair.Second))
            {
                Console.Error.WriteLine($"- {old}\n+ {now}");
            }
            throw new InvalidDataException("Tagged values differ from the source asset.");
        }
        Console.WriteLine($"Tagged {exports.Length} export(s) and wrote {output}");
        return 0;
    }

    private static string PackageName(string root, string file)
    {
        string path = Path.GetRelativePath(root, file).Replace('\\', '/');
        int content = path.IndexOf("Content/", StringComparison.Ordinal);
        return "/Game/" + Path.ChangeExtension(content < 0 ? path : path[(content + 8)..], null);
    }

    private static string? OuterName(UAsset asset, Import import) =>
        import.OuterIndex.IsImport() ? import.OuterIndex.ToImport(asset).ObjectName.ToString() : null;

    private static bool ParentIsGameClass(UAsset asset, ClassExport generated)
    {
        if (!generated.SuperStruct.IsImport())
        {
            return false;
        }
        Import parent = generated.SuperStruct.ToImport(asset);
        string? owner = OuterName(asset, parent);
        return owner == GameModule || owner == null
            || !owner.StartsWith("/Script/", StringComparison.Ordinal);
    }

    /// <summary>Gives names that only exist in the mapping a real name-map entry.</summary>
    private static object ResolveNames(object value, UAsset asset, HashSet<object> seen)
    {
        if (value is FName name)
        {
            return name.IsDummy && name.Value?.Value != null
                ? new FName(asset, name.Value, name.Number)
                : name;
        }
        Type type = value.GetType();
        if (type.IsPrimitive || type.IsEnum || value is string or FString or UAsset or Export
                or Import or FPackageIndex or Guid or Usmap
            || (type.Namespace?.StartsWith("UAssetAPI", StringComparison.Ordinal) != true
                && value is not IEnumerable)
            || (!type.IsValueType && !seen.Add(value)))
        {
            return value;
        }
        if (value is IDictionary dictionary)
        {
            foreach (DictionaryEntry entry in dictionary)
            {
                ResolveNames(entry.Key, asset, seen);
                if (entry.Value != null) ResolveNames(entry.Value, asset, seen);
            }
            return value;
        }
        if (value is IList list)
        {
            for (int index = 0; index < list.Count && list[index]?.GetType().IsPrimitive != true; index++)
            {
                if (list[index] is not { } item) continue;
                object resolved = ResolveNames(item, asset, seen);
                if (!ReferenceEquals(item, resolved)) list[index] = resolved;
            }
            return value;
        }
        const BindingFlags fields = BindingFlags.Instance | BindingFlags.Public
            | BindingFlags.NonPublic | BindingFlags.DeclaredOnly;
        for (Type? level = type; level != null && level != typeof(object); level = level.BaseType)
        {
            foreach (FieldInfo field in level.GetFields(fields))
            {
                if (field.IsInitOnly || field.FieldType.IsPrimitive
                    || typeof(UAsset).IsAssignableFrom(field.FieldType)
                    || field.GetValue(value) is not { } item)
                {
                    continue;
                }
                object resolved = ResolveNames(item, asset, seen);
                if (field.FieldType.IsValueType || !ReferenceEquals(item, resolved))
                {
                    field.SetValue(value, resolved);
                }
            }
        }
        return value;
    }

    private static void AddTypeNames(PropertyData property, UAsset asset)
    {
        void Add(FString? text) { if (text?.Value != null) asset.AddNameReference(text); }
        Add(property.PropertyType);
        Add(property.Name?.Value);
        switch (property)
        {
            // A null name would be written as entry 0 of the name map.
            case NamePropertyData { Value: null } empty:
                empty.Value = new FName(asset, new FString("None"));
                break;
            case NiagaraVariableBasePropertyData variable:
                Add(variable.VariableName?.Value);
                if (variable.TypeDef != null) AddTypeNames(variable.TypeDef, asset);
                break;
            case StructPropertyData structure:
                Add(structure.StructType?.Value);
                foreach (PropertyData child in structure.Value) AddTypeNames(child, asset);
                break;
            case ArrayPropertyData array:
                // Index storage leaves out the element type of an empty array.
                if (array.Value.Length == 0 && asset.Mappings.TryGetPropertyData(
                        array.Name, array.Ancestry, asset, out UsmapArrayData layout))
                {
                    array.ArrayType = new FName(asset, new FString(layout.InnerType.Type.ToString()));
                    if (layout.InnerType is UsmapStructData element)
                    {
                        array.DummyStruct = new StructPropertyData(
                            array.Name, new FName(asset, new FString(element.StructType)));
                    }
                }
                Add(array.ArrayType?.Value);
                if (array.DummyStruct != null) AddTypeNames(array.DummyStruct, asset);
                foreach (PropertyData child in array.Value) AddTypeNames(child, asset);
                break;
            case MapPropertyData map:
                foreach (KeyValuePair<PropertyData, PropertyData> pair in map.Value)
                {
                    AddTypeNames(pair.Key, asset);
                    AddTypeNames(pair.Value, asset);
                }
                break;
            case EnumPropertyData enumeration:
                Add(enumeration.EnumType?.Value);
                Add(enumeration.Value?.Value);
                break;
            case BytePropertyData { EnumType: { } byteEnum }:
                Add(byteEnum.Value);
                break;
        }
    }

    private static List<string> Values(UAsset asset) => asset.Exports.OfType<NormalExport>()
        .Select(export => export.ObjectName + ": " + string.Join(" | ", export.Data.Select(
            property => $"{property.Name}[{property.ArrayIndex}]={Text(property, asset)}")))
        .ToList();

    private static string Text(PropertyData property, UAsset asset) => property switch
    {
        NamePropertyData name => name.Value?.ToString() ?? "None",
        NiagaraVariablePropertyData variable =>
            $"{variable.VariableName}:{Text(variable.TypeDef, asset)}:{Convert.ToHexString(variable.VarData ?? [])}",
        NiagaraVariableWithOffsetPropertyData variable =>
            $"{variable.VariableName}:{Text(variable.TypeDef, asset)}:{variable.VariableOffset}",
        NiagaraVariableBasePropertyData variable =>
            $"{variable.VariableName}:{Text(variable.TypeDef, asset)}",
        // Niagara elements carry only a reader-made label, which depends on the
        // storage form, so the label is left out of the comparison.
        StructPropertyData structure => "{" + string.Join(",", structure.Value.Select(
            child => (child is NiagaraVariableBasePropertyData ? "" : child.Name + "=")
                + Text(child, asset))) + "}",
        ArrayPropertyData array => "[" + string.Join(",", array.Value.Select(
            child => Text(child, asset))) + "]",
        MapPropertyData map => "<" + string.Join(",", map.Value.Select(
            pair => Text(pair.Key, asset) + ":" + Text(pair.Value, asset))) + ">",
        ObjectPropertyData reference => reference.Value.IsNull() ? "null"
            : reference.Value.IsImport() ? reference.Value.ToImport(asset).ObjectName.ToString()
            : reference.Value.ToExport(asset).ObjectName.ToString(),
        _ => property.ToString() ?? string.Empty,
    };
}
