const fs = require("fs");
const path = require("path");

const [sourceJsonPath, outputJsonPath] = process.argv.slice(2);

if (!sourceJsonPath || !outputJsonPath) {
  throw new Error(
    "Usage: node build_native_partner_skill_asset.js <GrassBoss.mapped.json> <output.json>",
  );
}

const asset = JSON.parse(fs.readFileSync(sourceJsonPath, "utf8"));

const requireExport = (index, expectedName) => {
  const value = asset.Exports[index - 1];
  if (!value || value.ObjectName !== expectedName) {
    throw new Error(
      `Expected export ${index} to be ${expectedName}, got ${value?.ObjectName}`,
    );
  }
  return value;
};

const deepClone = (value) => JSON.parse(JSON.stringify(value));
const addUnique = (values, value) => {
  if (!values.includes(value)) {
    values.push(value);
  }
};
const dataProperty = (exportValue, name) => {
  const value = exportValue.Data.find((entry) => entry.Name === name);
  if (!value) {
    throw new Error(`Missing ${name} on ${exportValue.ObjectName}`);
  }
  return value;
};
const repairUnversionedArrayTypes = (value) => {
  let repaired = 0;
  if (Array.isArray(value)) {
    for (const entry of value) {
      repaired += repairUnversionedArrayTypes(entry);
    }
    return repaired;
  }
  if (value === null || typeof value !== "object") {
    return repaired;
  }
  if (
    value.$type ===
      "UAssetAPI.PropertyTypes.Objects.ArrayPropertyData, UAssetAPI" &&
    value.Name === "ChangedPropertyList" &&
    value.ArrayType === null
  ) {
    value.ArrayType = "StructProperty";
    repaired += 1;
  }
  for (const entry of Object.values(value)) {
    repaired += repairUnversionedArrayTypes(entry);
  }
  return repaired;
};

if (asset.Exports.length !== 29 || asset.Imports.length !== 165) {
  throw new Error(
    `Unexpected GrassBoss layout: ${asset.Exports.length} exports, ${asset.Imports.length} imports`,
  );
}

if (
  asset.Exports.some(
    (entry) =>
      entry.ObjectName === "PalPartnerSkillParameter_GEN_VARIABLE" ||
      entry.ObjectName === "SCS_Node_2",
  )
) {
  throw new Error("The source asset already contains the Zoe partner-skill component");
}

const repairedArrayCount = repairUnversionedArrayTypes(asset);
if (repairedArrayCount !== 1) {
  throw new Error(
    `Expected to repair one ChangedPropertyList array, repaired ${repairedArrayCount}`,
  );
}

const classExport = requireExport(1, "BP_NPC_GrassBoss_C");
const classDefaultObject = requireExport(2, "Default__BP_NPC_GrassBoss_C");
const componentTemplatePrototype = requireExport(
  25,
  "DefaultSceneRoot_GEN_VARIABLE",
);
const constructionNodePrototype = requireExport(27, "SCS_Node_1");
const constructionScript = requireExport(28, "SimpleConstructionScript_0");

const palPackageIndex =
  asset.Imports.findIndex(
    (entry) =>
      entry.ObjectName === "/Script/Pal" &&
      entry.ClassPackage === "/Script/CoreUObject" &&
      entry.ClassName === "Package",
  ) + 1;

if (palPackageIndex === 0) {
  throw new Error("Could not find the /Script/Pal package import");
}

const componentClassImportIndex = asset.Imports.length + 1;
asset.Imports.push({
  $type: "UAssetAPI.Import, UAssetAPI",
  ObjectName: "PalPartnerSkillParameterComponent",
  OuterIndex: -palPackageIndex,
  ClassPackage: "/Script/CoreUObject",
  ClassName: "Class",
  PackageName: null,
  bImportOptional: false,
});

const componentDefaultImportIndex = asset.Imports.length + 1;
asset.Imports.push({
  $type: "UAssetAPI.Import, UAssetAPI",
  ObjectName: "Default__PalPartnerSkillParameterComponent",
  OuterIndex: -palPackageIndex,
  ClassPackage: "/Script/Pal",
  ClassName: "PalPartnerSkillParameterComponent",
  PackageName: null,
  bImportOptional: false,
});

for (const name of [
  "ZoeSupportFire",
  "PalPartnerSkillParameter",
  "PalPartnerSkillParameter_GEN_VARIABLE",
  "PalPartnerSkillParameterComponent",
  "Default__PalPartnerSkillParameterComponent",
  "ActiveSkill",
  "PalPassivePartnerSkillActiveSkillParameters",
  "SkillName",
  "WazaID",
  "EPalWazaID",
  "UInt16Property",
  "Weapon_Use",
  "SCS_Node_2",
]) {
  addUnique(asset.NameMap, name);
}

const componentTemplateIndex = asset.Exports.length + 1;
const componentTemplate = deepClone(componentTemplatePrototype);
const namePropertyPrototype = dataProperty(
  constructionNodePrototype,
  "InternalVariableName",
);
const activeSkillProperty = {
  $type:
    "UAssetAPI.PropertyTypes.Structs.StructPropertyData, UAssetAPI",
  StructType: "PalPassivePartnerSkillActiveSkillParameters",
  SerializeNone: true,
  StructGUID: "{00000000-0000-0000-0000-000000000000}",
  SerializationControl: "NoExtension",
  Operation: "None",
  Name: "ActiveSkill",
  ArrayIndex: 0,
  PropertyGuid: null,
  IsZero: false,
  PropertyTagFlags: "None",
  PropertyTypeName: null,
  PropertyTagExtensions: "NoExtension",
  Value: [
    {
      ...deepClone(namePropertyPrototype),
      Name: "SkillName",
      Value: "ZoeSupportFire",
    },
    {
      $type:
        "UAssetAPI.PropertyTypes.Objects.EnumPropertyData, UAssetAPI",
      EnumType: "EPalWazaID",
      InnerType: "UInt16Property",
      Name: "WazaID",
      ArrayIndex: 0,
      PropertyGuid: null,
      IsZero: false,
      PropertyTagFlags: "None",
      PropertyTypeName: null,
      PropertyTagExtensions: "NoExtension",
      Value: "Weapon_Use",
    },
  ],
};
componentTemplate.Data = [activeSkillProperty];
componentTemplate.ObjectName = "PalPartnerSkillParameter_GEN_VARIABLE";
componentTemplate.ClassIndex = -componentClassImportIndex;
componentTemplate.TemplateIndex = -componentDefaultImportIndex;
componentTemplate.ObjectFlags =
  "RF_Public, RF_Transactional, RF_ArchetypeObject";
componentTemplate.SerializationBeforeSerializationDependencies = [1];
componentTemplate.CreateBeforeSerializationDependencies = [];
componentTemplate.SerializationBeforeCreateDependencies = [
  -componentClassImportIndex,
  -componentDefaultImportIndex,
];
componentTemplate.CreateBeforeCreateDependencies = [1];
asset.Exports.push(componentTemplate);

const constructionNodeIndex = asset.Exports.length + 1;
const constructionNode = deepClone(constructionNodePrototype);
constructionNode.ObjectName = "SCS_Node_2";
dataProperty(constructionNode, "ComponentClass").Value =
  -componentClassImportIndex;
dataProperty(constructionNode, "ComponentTemplate").Value =
  componentTemplateIndex;
dataProperty(constructionNode, "VariableGuid").Value[0].Value =
  "{7B1B055A-4CF4-4D4B-A574-7B68B04F3391}";
dataProperty(constructionNode, "InternalVariableName").Value =
  "PalPartnerSkillParameter";
constructionNode.CreateBeforeSerializationDependencies = [
  -componentClassImportIndex,
  componentTemplateIndex,
];
constructionNode.SerializationBeforeCreateDependencies = [-53, -161];
constructionNode.CreateBeforeCreateDependencies = [28];
asset.Exports.push(constructionNode);

for (const propertyName of ["RootNodes", "AllNodes"]) {
  const property = dataProperty(constructionScript, propertyName);
  const nodeReference = deepClone(property.Value[0]);
  nodeReference.Name = String(property.Value.length);
  nodeReference.Value = constructionNodeIndex;
  property.Value.push(nodeReference);
}

addUnique(
  constructionScript.CreateBeforeSerializationDependencies,
  constructionNodeIndex,
);
addUnique(
  classDefaultObject.SerializationBeforeSerializationDependencies,
  constructionNodeIndex,
);
addUnique(
  classDefaultObject.SerializationBeforeSerializationDependencies,
  componentTemplateIndex,
);

if (dataProperty(classExport, "SimpleConstructionScript").Value !== 28) {
  throw new Error("GrassBoss SimpleConstructionScript reference changed");
}

fs.mkdirSync(path.dirname(outputJsonPath), { recursive: true });
fs.writeFileSync(outputJsonPath, `${JSON.stringify(asset, null, 2)}\n`);
