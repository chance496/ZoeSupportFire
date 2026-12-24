using UAssetAPI;
using UAssetAPI.ExportTypes;
using UAssetAPI.Kismet.Bytecode.Expressions;
using UAssetAPI.Kismet.Bytecode;
using UAssetAPI.PropertyTypes.Objects;
using UAssetAPI.PropertyTypes.Structs;
using UAssetAPI.UnrealTypes;
using UAssetAPI.Unversioned;
using System.Globalization;

if (args.Length == 4 && args[0] == "check-game-layout")
{
    return GameLayout.Check(args[1], args[2], args[3]);
}

if (args.Length == 5 && args[0] == "tag-properties")
{
    return GameLayout.TagProperties(args[1], args[2], args[3], args[4]);
}

if (args.Length == 6 && args[0] == "rename-reference")
{
    return GameLayout.RenameReference(args[1], args[2], args[3], args[4], args[5]);
}

if (args.Length == 10 && args[0] == "clone-zsf-mounted-minigun-component")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    string destinationPackage = args[4];
    string destinationAssetName = args[5];
    double requestedInterval = double.Parse(
        args[6],
        CultureInfo.InvariantCulture
    );
    int requestedDamage = int.Parse(args[7], CultureInfo.InvariantCulture);
    double requestedBulletSpeed = double.Parse(
        args[8],
        CultureInfo.InvariantCulture
    );
    double requestedBulletAngle = double.Parse(
        args[9],
        CultureInfo.InvariantCulture
    );
    const string sourcePackage =
        "/Game/Pal/Blueprint/Character/Machine/CombatHeli/"
            + "BP_CombatHeliRpidWeaponComponent";
    const string sourceAssetName = "BP_CombatHeliRpidWeaponComponent";
    const string sourceBulletPackage =
        "/Game/Pal/Blueprint/OilRig/Cannon/BP_AAMachineGunBullet";
    const string sourceBulletClass = "BP_AAMachineGunBullet_C";
    const string sourceBulletDefault = "Default__BP_AAMachineGunBullet_C";
    const string mountedBulletPackage =
        "/Game/Pal/Blueprint/Weapon/Bullet/BP_NormalBullet_NPC";
    const string mountedBulletClass = "BP_NormalBullet_NPC_C";
    const string mountedBulletDefault = "Default__BP_NormalBullet_NPC_C";

    if (!destinationPackage.StartsWith(
            "/Game/Mods/ZoeSupportFire/",
            StringComparison.Ordinal
        )
        || !destinationPackage.EndsWith(
            "/" + destinationAssetName,
            StringComparison.Ordinal
        ))
    {
        throw new ArgumentException(
            "The mounted minigun component must use a matching mod-owned package and asset name."
        );
    }
    if (requestedInterval < 0.025 || requestedInterval > 0.2)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Mounted-minigun interval must stay in the inclusive 0.025..0.2 second range."
        );
    }
    if (requestedDamage < 1 || requestedDamage > 10000)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Mounted-minigun damage must stay in the inclusive 1..10000 range."
        );
    }
    if (requestedBulletSpeed < 1000.0 || requestedBulletSpeed > 100000.0)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Mounted-minigun bullet speed must stay in the inclusive 1000..100000 range."
        );
    }
    if (requestedBulletAngle < 0.0 || requestedBulletAngle > 10.0)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Mounted-minigun bullet angle must stay in the inclusive 0..10 degree range."
        );
    }

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    if (loadedAsset.FolderName?.Value != sourcePackage)
    {
        throw new InvalidDataException(
            $"Unexpected rapid-weapon component package: {loadedAsset.FolderName?.Value}"
        );
    }

    NormalExport sourceClassDefaultObject = loadedAsset.Exports
        .OfType<NormalExport>()
        .Single(entry => entry.ObjectName.ToString() ==
            $"Default__{sourceAssetName}_C");
    ObjectPropertyData sourceBulletClassProperty = sourceClassDefaultObject.Data
        .OfType<ObjectPropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_BulletClass");
    Import sourceBulletClassImport = sourceBulletClassProperty.Value
        .ToImport(loadedAsset);
    Import sourceBulletPackageImport = sourceBulletClassImport.OuterIndex
        .ToImport(loadedAsset);
    if (
        sourceBulletClassImport.ObjectName.ToString() != sourceBulletClass
        || sourceBulletPackageImport.ObjectName.ToString() != sourceBulletPackage
    )
    {
        throw new InvalidDataException(
            "Current-game mounted-minigun bullet class no longer matches the "
                + $"pinned AA source: class={sourceBulletClassImport.ObjectName} "
                + $"package={sourceBulletPackageImport.ObjectName}"
        );
    }

    Dictionary<string, string> replacements = new()
    {
        [sourcePackage] = destinationPackage,
        [$"{sourceAssetName}_C"] = $"{destinationAssetName}_C",
        [$"Default__{sourceAssetName}_C"] =
            $"Default__{destinationAssetName}_C",
        [$"ExecuteUbergraph_{sourceAssetName}"] =
            $"ExecuteUbergraph_{destinationAssetName}",
        [sourceBulletPackage] = mountedBulletPackage,
        [sourceBulletClass] = mountedBulletClass,
        [sourceBulletDefault] = mountedBulletDefault,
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
    loadedAsset.FolderName = new FString(destinationPackage);

    NormalExport classDefaultObject = sourceClassDefaultObject;
    DoublePropertyData shootInterval = classDefaultObject.Data
        .OfType<DoublePropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_ShootInterval");
    IntPropertyData weaponDamage = classDefaultObject.Data
        .OfType<IntPropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_WeaponDamage");
    DoublePropertyData bulletSpeed = classDefaultObject.Data
        .OfType<DoublePropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_BulletSpeed");
    DoublePropertyData bulletAngle = classDefaultObject.Data
        .OfType<DoublePropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_BulletAngle");
    if (
        Math.Abs(shootInterval.Value - 0.1) > 0.000001
        || weaponDamage.Value != 100
        || Math.Abs(bulletSpeed.Value - 30000.0) > 0.000001
        || Math.Abs(bulletAngle.Value - 1.0) > 0.000001
    )
    {
        throw new InvalidDataException(
            "Current-game mounted-minigun CDO no longer matches the pinned "
                + $"interval=0.1 damage=100 speed=30000 angle=1 contract: "
                + $"interval={shootInterval.Value.ToString(CultureInfo.InvariantCulture)} "
                + $"damage={weaponDamage.Value} "
                + $"speed={bulletSpeed.Value.ToString(CultureInfo.InvariantCulture)} "
                + $"angle={bulletAngle.Value.ToString(CultureInfo.InvariantCulture)}"
        );
    }
    shootInterval.Value = requestedInterval;
    weaponDamage.Value = requestedDamage;
    bulletSpeed.Value = requestedBulletSpeed;
    bulletAngle.Value = requestedBulletAngle;

    EFunctionFlags stockTriggerFlags =
        EFunctionFlags.FUNC_Net
        | EFunctionFlags.FUNC_NetReliable
        | EFunctionFlags.FUNC_NetMulticast
        | EFunctionFlags.FUNC_BlueprintCallable
        | EFunctionFlags.FUNC_BlueprintEvent;
    EFunctionFlags localTriggerFlags =
        EFunctionFlags.FUNC_BlueprintCallable
        | EFunctionFlags.FUNC_BlueprintEvent;
    const int stockNetworkFunctionExtrasLength = 10;
    const int localFunctionExtrasLength = 8;
    foreach (string functionName in new[] { "PullTrigger", "ReleaseTrigger" })
    {
        FunctionExport function = loadedAsset.Exports
            .OfType<FunctionExport>()
            .Single(entry => entry.ObjectName.ToString() == functionName);
        if (function.FunctionFlags != stockTriggerFlags)
        {
            throw new InvalidDataException(
                $"Current-game {functionName} flags changed: {function.FunctionFlags}"
            );
        }
        if (function.ScriptBytecode == null || function.ScriptBytecode.Length == 0)
        {
            throw new InvalidDataException(
                $"Current-game {functionName} has no Blueprint body"
            );
        }
        if (
            function.Extras == null
            || function.Extras.Length != stockNetworkFunctionExtrasLength
            || function.Extras.Any(value => value != 0)
        )
        {
            throw new InvalidDataException(
                $"Current-game {functionName} network serialization tail changed: "
                    + $"length={function.Extras?.Length ?? -1}"
            );
        }

        // UFunction serializes a two-byte RepOffset while FUNC_Net is set.
        // UAssetAPI intentionally leaves this conditional field in Extras.
        // Once the RPC flags are removed, leaving those two bytes behind makes
        // Unreal consume 52 bytes from a 54-byte export and abort async loading.
        function.Extras = function.Extras[..localFunctionExtrasLength];
        function.FunctionFlags = localTriggerFlags;
    }

    FunctionExport shootBullet = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "ShootBullet");
    if (shootBullet.ScriptBytecode == null || shootBullet.ScriptBytecode.Length == 0)
    {
        throw new InvalidDataException(
            "Current-game ShootBullet has no Blueprint body"
        );
    }

    loadedAsset.Write(outputPath);
    Console.WriteLine(
        $"Cloned local mounted minigun component to {destinationPackage}: "
            + "PullTrigger/ReleaseTrigger=BlueprintCallable local, "
            + "network RepOffset tails removed, "
            + "stock timer and ShootBullet bytecode preserved, "
            + $"bullet={mountedBulletPackage}.{mountedBulletClass}, "
            + $"CDO interval={requestedInterval.ToString(CultureInfo.InvariantCulture)} "
            + $"damage={requestedDamage} "
            + $"speed={requestedBulletSpeed.ToString(CultureInfo.InvariantCulture)} "
            + $"angle={requestedBulletAngle.ToString(CultureInfo.InvariantCulture)}"
    );
    return 0;
}

if (args.Length == 9 && args[0] == "verify-zsf-mounted-minigun-component")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string expectedPackage = args[3];
    string expectedAssetName = args[4];
    const string expectedBulletPackage =
        "/Game/Pal/Blueprint/Weapon/Bullet/BP_NormalBullet_NPC";
    const string expectedBulletClass = "BP_NormalBullet_NPC_C";
    const string expectedBulletDefault = "Default__BP_NormalBullet_NPC_C";
    const string forbiddenBulletPackage =
        "/Game/Pal/Blueprint/OilRig/Cannon/BP_AAMachineGunBullet";
    const string forbiddenBulletClass = "BP_AAMachineGunBullet_C";
    const string forbiddenBulletDefault = "Default__BP_AAMachineGunBullet_C";
    double expectedInterval = double.Parse(
        args[5],
        CultureInfo.InvariantCulture
    );
    int expectedDamage = int.Parse(args[6], CultureInfo.InvariantCulture);
    double expectedBulletSpeed = double.Parse(
        args[7],
        CultureInfo.InvariantCulture
    );
    double expectedBulletAngle = double.Parse(
        args[8],
        CultureInfo.InvariantCulture
    );

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    if (loadedAsset.FolderName?.Value != expectedPackage)
    {
        throw new InvalidDataException(
            $"Unexpected mounted minigun package: {loadedAsset.FolderName?.Value}"
        );
    }
    IReadOnlyList<FString> names = loadedAsset.GetNameMapIndexList();
    foreach ((string expectedName, int expectedCount) in new[]
    {
        (expectedPackage, 1),
        ($"{expectedAssetName}_C", 1),
        ($"Default__{expectedAssetName}_C", 1),
        ($"ExecuteUbergraph_{expectedAssetName}", 1),
        (expectedBulletPackage, 1),
        (expectedBulletClass, 1),
        (expectedBulletDefault, 1),
    })
    {
        int actualCount = names.Count(entry => entry.Value == expectedName);
        if (actualCount != expectedCount)
        {
            throw new InvalidDataException(
                $"Expected {expectedCount} name-map entry for {expectedName}, found {actualCount}"
            );
        }
    }
    foreach (string forbiddenName in new[]
    {
        forbiddenBulletPackage,
        forbiddenBulletClass,
        forbiddenBulletDefault,
    })
    {
        int actualCount = names.Count(entry => entry.Value == forbiddenName);
        if (actualCount != 0)
        {
            throw new InvalidDataException(
                $"Mounted minigun retains forbidden AA bullet name {forbiddenName}"
            );
        }
    }

    EFunctionFlags expectedLocalFlags =
        EFunctionFlags.FUNC_BlueprintCallable
        | EFunctionFlags.FUNC_BlueprintEvent;
    const int expectedLocalFunctionSerialSize = 52;
    const int expectedLocalFunctionExtrasLength = 8;
    foreach (string functionName in new[] { "PullTrigger", "ReleaseTrigger" })
    {
        FunctionExport function = loadedAsset.Exports
            .OfType<FunctionExport>()
            .Single(entry => entry.ObjectName.ToString() == functionName);
        if (function.FunctionFlags != expectedLocalFlags)
        {
            throw new InvalidDataException(
                $"{functionName} is not a local Blueprint function: {function.FunctionFlags}"
            );
        }
        if (function.ScriptBytecode == null || function.ScriptBytecode.Length == 0)
        {
            throw new InvalidDataException($"{functionName} body is empty");
        }
        if (
            function.SerialSize != expectedLocalFunctionSerialSize
            || function.Extras == null
            || function.Extras.Length != expectedLocalFunctionExtrasLength
            || function.Extras.Any(value => value != 0)
        )
        {
            throw new InvalidDataException(
                $"{functionName} local serialization contract mismatch: "
                    + $"serial_size={function.SerialSize} "
                    + $"extras={function.Extras?.Length ?? -1}"
            );
        }
    }
    FunctionExport shootBullet = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "ShootBullet");
    if (shootBullet.ScriptBytecode == null || shootBullet.ScriptBytecode.Length == 0)
    {
        throw new InvalidDataException("ShootBullet body is empty");
    }
    NormalExport classDefaultObject = loadedAsset.Exports
        .OfType<NormalExport>()
        .Single(entry => entry.ObjectName.ToString() ==
            $"Default__{expectedAssetName}_C");
    DoublePropertyData shootInterval = classDefaultObject.Data
        .OfType<DoublePropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_ShootInterval");
    IntPropertyData weaponDamage = classDefaultObject.Data
        .OfType<IntPropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_WeaponDamage");
    DoublePropertyData bulletSpeed = classDefaultObject.Data
        .OfType<DoublePropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_BulletSpeed");
    DoublePropertyData bulletAngle = classDefaultObject.Data
        .OfType<DoublePropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_BulletAngle");
    ObjectPropertyData bulletClass = classDefaultObject.Data
        .OfType<ObjectPropertyData>()
        .Single(entry => entry.Name.ToString() == "Const_BulletClass");
    Import bulletClassImport = bulletClass.Value.ToImport(loadedAsset);
    Import bulletPackageImport = bulletClassImport.OuterIndex
        .ToImport(loadedAsset);
    if (
        Math.Abs(shootInterval.Value - expectedInterval) > 0.000001
        || weaponDamage.Value != expectedDamage
        || Math.Abs(bulletSpeed.Value - expectedBulletSpeed) > 0.000001
        || Math.Abs(bulletAngle.Value - expectedBulletAngle) > 0.000001
        || bulletClassImport.ObjectName.ToString() != expectedBulletClass
        || bulletPackageImport.ObjectName.ToString() != expectedBulletPackage
    )
    {
        throw new InvalidDataException(
            "Mounted-minigun CDO contract mismatch: "
                + $"interval={shootInterval.Value.ToString(CultureInfo.InvariantCulture)} "
                + $"damage={weaponDamage.Value} "
                + $"speed={bulletSpeed.Value.ToString(CultureInfo.InvariantCulture)} "
                + $"angle={bulletAngle.Value.ToString(CultureInfo.InvariantCulture)} "
                + $"bullet={bulletPackageImport.ObjectName}.{bulletClassImport.ObjectName}"
        );
    }

    Console.WriteLine(
        $"Verified local mounted minigun component {expectedPackage}: "
            + $"triggers=52-byte-local imports={loadedAsset.Imports.Count} "
            + $"exports={loadedAsset.Exports.Count} "
            + $"interval={expectedInterval.ToString(CultureInfo.InvariantCulture)} "
            + $"damage={expectedDamage} "
            + $"speed={expectedBulletSpeed.ToString(CultureInfo.InvariantCulture)} "
            + $"angle={expectedBulletAngle.ToString(CultureInfo.InvariantCulture)} "
            + $"bullet={expectedBulletPackage}.{expectedBulletClass}"
    );
    return 0;
}

if (args.Length == 8 && args[0] == "clone-zoe-machinegun")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    string destinationPackage = args[4];
    string destinationAssetName = args[5];
    double requestedInterval = double.Parse(
        args[6],
        CultureInfo.InvariantCulture
    );
    int requestedDamage = int.Parse(args[7], CultureInfo.InvariantCulture);
    const string sourcePackage =
        "/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss";
    const string sourceAssetName = "BP_AssaultRifle_NPC_GrassBoss";

    if (!destinationPackage.StartsWith(
            "/Game/Mods/ZoeSupportFire/",
            StringComparison.Ordinal
        )
        || !destinationPackage.EndsWith(
            "/" + destinationAssetName,
            StringComparison.Ordinal
        ))
    {
        throw new ArgumentException(
            "The helicopter machine gun must use a matching mod-owned package and asset name."
        );
    }
    if (requestedInterval < 0.05 || requestedInterval > 0.2)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Zoe machine-gun interval must stay in the inclusive 0.05..0.2 second range."
        );
    }
    if (requestedDamage < 40 || requestedDamage > 80)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Zoe machine-gun base damage must stay in the inclusive 40..80 range."
        );
    }

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    if (loadedAsset.FolderName?.Value != sourcePackage)
    {
        throw new InvalidDataException(
            $"Unexpected Zoe rifle package: {loadedAsset.FolderName?.Value}"
        );
    }

    Dictionary<string, string> replacements = new()
    {
        [sourcePackage] = destinationPackage,
        [$"{sourceAssetName}_C"] = $"{destinationAssetName}_C",
        [$"Default__{sourceAssetName}_C"] =
            $"Default__{destinationAssetName}_C",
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
    loadedAsset.FolderName = new FString(destinationPackage);

    FunctionExport Function(string name) => loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == name);
    EX_DoubleConst[] intervalConstants = Function("GetShootInterval")
        .ScriptBytecode.OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_DoubleConst>()
        .ToArray();
    EX_IntConst[] damageConstants = Function("GetNPCWeaponDamage")
        .ScriptBytecode.OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_IntConst>()
        .ToArray();
    EX_FloatConst[] blurConstants = Function("GetDefaultBlurAngle")
        .ScriptBytecode.OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_FloatConst>()
        .ToArray();
    if (
        intervalConstants.Length != 1
        || Math.Abs(intervalConstants[0].Value - 0.20000000298023224) > 0.000001
        || damageConstants.Length != 1
        || damageConstants[0].Value != 40
        || blurConstants.Length != 1
        || Math.Abs(blurConstants[0].Value - 4.0f) > 0.000001f
    )
    {
        throw new InvalidDataException(
            "Current-game Zoe rifle constants do not match the pinned 0.2s/40/4 source contract."
        );
    }
    intervalConstants[0].Value = requestedInterval;
    damageConstants[0].Value = requestedDamage;

    loadedAsset.Write(outputPath);
    Console.WriteLine(
        $"Cloned Zoe helicopter machine gun to {destinationPackage}: "
            + $"interval={requestedInterval.ToString(CultureInfo.InvariantCulture)}s "
            + $"damage={requestedDamage} blur=4"
    );
    return 0;
}

if (args.Length == 6 && args[0] == "patch-zoe-machinegun")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    double requestedInterval = double.Parse(
        args[4],
        CultureInfo.InvariantCulture
    );
    int requestedDamage = int.Parse(args[5], CultureInfo.InvariantCulture);

    if (requestedInterval < 0.05 || requestedInterval > 0.2)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Zoe machine-gun interval must stay in the inclusive 0.05..0.2 second range."
        );
    }
    if (requestedDamage < 40 || requestedDamage > 80)
    {
        throw new ArgumentOutOfRangeException(
            nameof(args),
            "Zoe machine-gun base damage must stay in the inclusive 40..80 range."
        );
    }

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    const string expectedPackage =
        "/Game/Pal/Blueprint/Weapon/NPCWeapon/BP_AssaultRifle_NPC_GrassBoss";
    if (loadedAsset.FolderName?.Value != expectedPackage)
    {
        throw new InvalidDataException(
            $"Unexpected Zoe rifle package: {loadedAsset.FolderName?.Value}"
        );
    }

    string expectedAssetName = expectedPackage.Split('/').Last();
    IReadOnlyList<FString> names = loadedAsset.GetNameMapIndexList();
    foreach ((string expectedName, int expectedCount) in new[]
    {
        (expectedPackage, 1),
        ($"{expectedAssetName}_C", 1),
        ($"Default__{expectedAssetName}_C", 1),
    })
    {
        int actualCount = names.Count(entry => entry.Value == expectedName);
        if (actualCount != expectedCount)
        {
            throw new InvalidDataException(
                $"Expected {expectedCount} name-map entry for {expectedName}, found {actualCount}"
            );
        }
    }
    bool inheritsAssaultRifle = loadedAsset.Imports.Any(entry =>
        entry.ClassName.ToString() == "BlueprintGeneratedClass"
        && entry.ObjectName.ToString() == "BP_AssaultRifleBase_C"
    );
    if (!inheritsAssaultRifle)
    {
        throw new InvalidDataException(
            "Zoe machine gun no longer inherits BP_AssaultRifleBase_C"
        );
    }

    FunctionExport shootIntervalFunction = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "GetShootInterval");
    EX_DoubleConst[] intervalConstants = shootIntervalFunction.ScriptBytecode
        .OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_DoubleConst>()
        .ToArray();
    if (
        intervalConstants.Length != 1
        || Math.Abs(intervalConstants[0].Value - 0.20000000298023224) > 0.000001
    )
    {
        throw new InvalidDataException(
            "Current-game GetShootInterval must contain exactly one stock 0.2-second constant; "
                + $"found [{string.Join(',', intervalConstants.Select(entry => entry.Value.ToString(CultureInfo.InvariantCulture)))}]"
        );
    }

    FunctionExport npcDamageFunction = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "GetNPCWeaponDamage");
    EX_IntConst[] damageConstants = npcDamageFunction.ScriptBytecode
        .OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_IntConst>()
        .ToArray();
    if (damageConstants.Length != 1 || damageConstants[0].Value != 40)
    {
        throw new InvalidDataException(
            "Current-game GetNPCWeaponDamage must contain exactly one stock damage constant 40; "
                + $"found [{string.Join(',', damageConstants.Select(entry => entry.Value))}]"
        );
    }

    FunctionExport blurFunction = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "GetDefaultBlurAngle");
    EX_FloatConst[] blurConstants = blurFunction.ScriptBytecode
        .OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_FloatConst>()
        .ToArray();
    if (
        blurConstants.Length != 1
        || Math.Abs(blurConstants[0].Value - 4.0f) > 0.000001f
    )
    {
        throw new InvalidDataException(
            "Current-game GetDefaultBlurAngle must remain the stock 4.0; "
                + $"found [{string.Join(',', blurConstants.Select(entry => entry.Value.ToString(CultureInfo.InvariantCulture)))}]"
        );
    }

    intervalConstants[0].Value = requestedInterval;
    damageConstants[0].Value = requestedDamage;
    loadedAsset.Write(outputPath);
    Console.WriteLine(
        $"Patched Zoe rifle interval={requestedInterval.ToString(CultureInfo.InvariantCulture)}s "
            + $"damage={requestedDamage} blur={blurConstants[0].Value.ToString(CultureInfo.InvariantCulture)}; "
            + $"wrote {outputPath}"
    );
    return 0;
}

if (args.Length == 7 && args[0] == "verify-zoe-machinegun")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    double expectedInterval = double.Parse(
        args[3],
        CultureInfo.InvariantCulture
    );
    int expectedDamage = int.Parse(args[4], CultureInfo.InvariantCulture);
    float expectedBlur = float.Parse(args[5], CultureInfo.InvariantCulture);
    string expectedPackage = args[6];

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    if (loadedAsset.FolderName?.Value != expectedPackage)
    {
        throw new InvalidDataException(
            $"Unexpected Zoe rifle package: {loadedAsset.FolderName?.Value}"
        );
    }

    string expectedAssetName = expectedPackage.Split('/').Last();
    IReadOnlyList<FString> names = loadedAsset.GetNameMapIndexList();
    foreach ((string expectedName, int expectedCount) in new[]
    {
        (expectedPackage, 1),
        ($"{expectedAssetName}_C", 1),
        ($"Default__{expectedAssetName}_C", 1),
    })
    {
        int actualCount = names.Count(entry => entry.Value == expectedName);
        if (actualCount != expectedCount)
        {
            throw new InvalidDataException(
                $"Expected {expectedCount} name-map entry for {expectedName}, found {actualCount}"
            );
        }
    }
    bool inheritsAssaultRifle = loadedAsset.Imports.Any(entry =>
        entry.ClassName.ToString() == "BlueprintGeneratedClass"
        && entry.ObjectName.ToString() == "BP_AssaultRifleBase_C"
    );
    if (!inheritsAssaultRifle)
    {
        throw new InvalidDataException(
            "Zoe machine gun no longer inherits BP_AssaultRifleBase_C"
        );
    }

    FunctionExport Function(string name) => loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == name);

    EX_DoubleConst[] intervalConstants = Function("GetShootInterval")
        .ScriptBytecode.OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_DoubleConst>()
        .ToArray();
    EX_IntConst[] damageConstants = Function("GetNPCWeaponDamage")
        .ScriptBytecode.OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_IntConst>()
        .ToArray();
    EX_FloatConst[] blurConstants = Function("GetDefaultBlurAngle")
        .ScriptBytecode.OfType<EX_Let>()
        .Select(entry => entry.Expression)
        .OfType<EX_FloatConst>()
        .ToArray();
    if (
        intervalConstants.Length != 1
        || Math.Abs(intervalConstants[0].Value - expectedInterval) > 0.000001
        || damageConstants.Length != 1
        || damageConstants[0].Value != expectedDamage
        || blurConstants.Length != 1
        || Math.Abs(blurConstants[0].Value - expectedBlur) > 0.000001f
    )
    {
        throw new InvalidDataException(
            "Zoe machine-gun contract mismatch: "
                + $"interval=[{string.Join(',', intervalConstants.Select(entry => entry.Value.ToString(CultureInfo.InvariantCulture)))}] "
                + $"damage=[{string.Join(',', damageConstants.Select(entry => entry.Value))}] "
                + $"blur=[{string.Join(',', blurConstants.Select(entry => entry.Value.ToString(CultureInfo.InvariantCulture)))}]"
        );
    }
    Console.WriteLine(
        $"Verified Zoe machine gun: interval={expectedInterval.ToString(CultureInfo.InvariantCulture)}s "
            + $"damage={expectedDamage} blur={expectedBlur.ToString(CultureInfo.InvariantCulture)} "
            + $"imports={loadedAsset.Imports.Count} exports={loadedAsset.Exports.Count}"
    );
    return 0;
}

if (args.Length == 8 && args[0] == "set-material-color")
{
    string inputPath = args[1];
    string mappingsPath = args[2];
    string outputPath = args[3];
    float red = float.Parse(args[4], CultureInfo.InvariantCulture);
    float green = float.Parse(args[5], CultureInfo.InvariantCulture);
    float blue = float.Parse(args[6], CultureInfo.InvariantCulture);
    float alpha = float.Parse(args[7], CultureInfo.InvariantCulture);

    foreach (float channel in new[] { red, green, blue, alpha })
    {
        if (channel < 0.0f || channel > 1.0f)
        {
            throw new ArgumentOutOfRangeException(
                nameof(args),
                "Material color channels must be in the inclusive 0..1 range."
            );
        }
    }

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    FLinearColor requested = new(red, green, blue, alpha);
    System.Drawing.Color previewColor = LinearHelpers.Convert(requested);
    int expressionUpdates = 0;
    int inputUpdates = 0;

    foreach (NormalExport export in loadedAsset.Exports.OfType<NormalExport>())
    {
        if (export.ObjectName.ToString().StartsWith(
            "MaterialExpressionVectorParameter",
            StringComparison.Ordinal
        ))
        {
            foreach (StructPropertyData container in export.Data
                .OfType<StructPropertyData>()
                .Where(entry => entry.Name.ToString() == "DefaultValue"))
            {
                foreach (LinearColorPropertyData value in container.Value
                    .OfType<LinearColorPropertyData>())
                {
                    value.Value = requested;
                    expressionUpdates++;
                }
            }
        }

        foreach (StructPropertyData container in export.Data
            .OfType<StructPropertyData>()
            .Where(entry => entry.Name.ToString() == "BaseColor"))
        {
            foreach (ColorMaterialInputPropertyData input in container.Value
                .OfType<ColorMaterialInputPropertyData>())
            {
                input.Value.Value = previewColor;
                inputUpdates++;
            }
        }
    }

    if (expressionUpdates == 0 || inputUpdates == 0)
    {
        throw new InvalidDataException(
            $"Expected a vector expression and BaseColor input; updated "
                + $"expressions={expressionUpdates}, inputs={inputUpdates}."
        );
    }

    loadedAsset.Write(outputPath);
    Console.WriteLine(
        $"Set material color to ({red}, {green}, {blue}, {alpha}); "
            + $"expressions={expressionUpdates}, inputs={inputUpdates}; "
            + $"wrote {outputPath}"
    );
    return 0;
}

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

if (args.Length == 3 && args[0] == "verify-zsf-salvo-single-pulse")
{
    string inputPath = args[1];
    string mappingsPath = args[2];

    Usmap mappings = new(mappingsPath);
    UAsset loadedAsset = new(inputPath, EngineVersion.VER_UE5_1, mappings);
    const string graphName =
        "ExecuteUbergraph_BP_ZoeMultiGuidedMissileLauncher_Salvo_NPC";

    FunctionExport graph = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == graphName);
    FunctionExport pullEvent = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "OnPullTrigger");
    FunctionExport reloadEvent = loadedAsset.Exports
        .OfType<FunctionExport>()
        .Single(entry => entry.ObjectName.ToString() == "OnReloadStart");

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

    List<(string Target, bool IsImport, string Expression)> Calls(
        FunctionExport function
    )
    {
        List<(string Target, bool IsImport, string Expression)> calls = [];

        void Walk(KismetExpression expression)
        {
            if (expression is EX_FinalFunction finalFunction)
            {
                calls.Add((
                    Resolve(finalFunction.StackNode),
                    finalFunction.StackNode.IsImport(),
                    expression.GetType().Name
                ));
            }
            else if (expression is EX_VirtualFunction virtualFunction)
            {
                calls.Add((
                    virtualFunction.VirtualFunctionName.ToString(),
                    false,
                    expression.GetType().Name
                ));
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
                    Walk(child);
                }
                else if (value is IEnumerable<KismetExpression> children)
                {
                    foreach (KismetExpression item in children)
                    {
                        Walk(item);
                    }
                }
            }
        }

        foreach (KismetExpression expression in function.ScriptBytecode)
        {
            Walk(expression);
        }
        return calls;
    }

    List<(string Target, bool IsImport, string Expression)> graphCalls =
        Calls(graph);
    int parentPullCalls = graphCalls.Count(entry =>
        entry.Target == "OnPullTrigger" && entry.IsImport
    );
    int delayCalls = graphCalls.Count(entry => entry.Target == "Delay");
    int pullGraphCalls = Calls(pullEvent).Count(entry =>
        entry.Target == graphName && !entry.IsImport
    );
    int reloadGraphCalls = Calls(reloadEvent).Count(entry =>
        entry.Target == graphName && !entry.IsImport
    );

    if (parentPullCalls != 1 || delayCalls != 0)
    {
        string callSummary = string.Join(
            ", ",
            graphCalls.Select(entry =>
                $"{entry.Expression}:{entry.Target}:import={entry.IsImport}"
            )
        );
        throw new InvalidDataException(
            "Salvo child must contain exactly one inherited OnPullTrigger call "
                + $"and zero Delay calls; parent-pulls={parentPullCalls}, "
                + $"delays={delayCalls}, calls=[{callSummary}]"
        );
    }
    if (pullGraphCalls != 1 || reloadGraphCalls != 1)
    {
        throw new InvalidDataException(
            "Salvo event dispatch is malformed; "
                + $"pull-graph-calls={pullGraphCalls}, "
                + $"reload-graph-calls={reloadGraphCalls}"
        );
    }

    Console.WriteLine(
        "Verified ZSF salvo single-pulse child: "
            + $"parent-pulls={parentPullCalls}, delays={delayCalls}, "
            + $"pull-dispatch={pullGraphCalls}, reload-dispatch={reloadGraphCalls}"
    );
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
    Console.Error.WriteLine(
        "   or: UAssetWriter set-material-color <input.uasset> <mappings.usmap> <output.uasset> <r> <g> <b> <a>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter patch-zoe-machinegun <input.uasset> <mappings.usmap> <output.uasset> <interval-seconds> <base-damage>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter clone-zoe-machinegun <input.uasset> <mappings.usmap> <output.uasset> <destination-package> <destination-name> <interval-seconds> <base-damage>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter verify-zoe-machinegun <input.uasset> <mappings.usmap> <interval-seconds> <base-damage> <blur-angle> <package-path>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter clone-zsf-mounted-minigun-component <input.uasset> <mappings.usmap> <output.uasset> <destination-package> <destination-name> <interval-seconds> <damage> <bullet-speed> <bullet-angle>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter verify-zsf-mounted-minigun-component <input.uasset> <mappings.usmap> <package-path> <asset-name> <interval-seconds> <damage> <bullet-speed> <bullet-angle>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter verify-zsf-salvo-single-pulse <input.uasset> <mappings.usmap>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter check-game-layout <mappings.usmap> <assets-root> <game-file-list.txt>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter tag-properties <input.uasset> <cook-mappings.usmap> <game-parents-root> <output.uasset>"
    );
    Console.Error.WriteLine(
        "   or: UAssetWriter rename-reference <input.uasset> <mappings.usmap> <output.uasset> <old-text> <new-text>"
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
