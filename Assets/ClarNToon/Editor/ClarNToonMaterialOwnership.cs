#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using UnityEditor;
using UnityEngine;

namespace lilToon
{
    internal enum ClarNToonMaterialEligibility
    {
        AlreadyClarNToon,
        FakeShadow,
        UnsupportedSpecial,
        ConvertibleSource,
        NonLilToon
    }

    internal enum ClarNToonPathSlotStatus
    {
        Available,
        OwnedBySameSource,
        OccupiedByOther
    }

    /// <summary>
    /// Single source of truth for material conversion eligibility, disk-slot ownership,
    /// and proven source-to-clone indexing shared by ClarNToonAvatarTool and ClarNToonAnimationRemapper.
    /// Never guesses across untagged legacy filenames or overwrites unowned non-ClarNToon assets.
    /// </summary>
    internal static class ClarNToonMaterialOwnership
    {
        internal static ClarNToonMaterialEligibility ClassifySourceMaterial(Material mat)
        {
            if (mat == null || mat.shader == null) return ClarNToonMaterialEligibility.NonLilToon;
            string shaderName = mat.shader.name ?? "";
            if (shaderName.Contains("ClarNToon")) return ClarNToonMaterialEligibility.AlreadyClarNToon;
            if (ClarNToonAvatarTool.IsLilToonFakeShadowMaterial(mat)) return ClarNToonMaterialEligibility.FakeShadow;
            if (ClarNToonAvatarTool.IsUnsupportedSpecialLilToonShader(mat.shader)) return ClarNToonMaterialEligibility.UnsupportedSpecial;
            if (ClarNToonAvatarTool.TargetShaderName(mat.shader) != null) return ClarNToonMaterialEligibility.ConvertibleSource;
            return ClarNToonMaterialEligibility.NonLilToon;
        }

        internal static bool IsOwnedClarNToonCloneForSource(Material diskMat, string srcKey, string expectedSuffix)
        {
            if (diskMat == null || diskMat.shader == null || string.IsNullOrEmpty(srcKey)) return false;

            string diskKey = diskMat.GetTag(ClarNToonAvatarTool.SourceGuidTagKey, false, "");
            if (string.IsNullOrEmpty(diskKey) || !string.Equals(diskKey, srcKey, StringComparison.OrdinalIgnoreCase))
                return false;

            if (string.Equals(expectedSuffix, "_DisabledForClarNToon", StringComparison.OrdinalIgnoreCase))
                return ClarNToonAvatarTool.IsLilToonFakeShadowMaterial(diskMat);

            return diskMat.shader.name != null && diskMat.shader.name.Contains("ClarNToon");
        }

        internal static ClarNToonPathSlotStatus InspectMaterialOutputSlot(
            string candidatePath,
            Material srcMat,
            string srcPath,
            string srcKey,
            string expectedSuffix,
            HashSet<string> usedAssetPaths)
        {
            if (string.IsNullOrEmpty(candidatePath)) return ClarNToonPathSlotStatus.OccupiedByOther;
            if (usedAssetPaths != null && usedAssetPaths.Contains(candidatePath))
                return ClarNToonPathSlotStatus.OccupiedByOther;
            if (!string.IsNullOrEmpty(srcPath) && string.Equals(candidatePath, srcPath, StringComparison.OrdinalIgnoreCase))
                return ClarNToonPathSlotStatus.OccupiedByOther;

            UnityEngine.Object existingObj = AssetDatabase.LoadMainAssetAtPath(candidatePath);
            if (existingObj == null) return ClarNToonPathSlotStatus.Available;

            Material diskMat = existingObj as Material;
            if (diskMat != null && diskMat != srcMat && IsOwnedClarNToonCloneForSource(diskMat, srcKey, expectedSuffix))
                return ClarNToonPathSlotStatus.OwnedBySameSource;

            // Any other asset on disk (including a reverted stock lilToon material, another shader,
            // an untagged legacy clone, or a different source's clone) MUST be treated as occupied!
            return ClarNToonPathSlotStatus.OccupiedByOther;
        }

    }

    /// <summary>
    /// Proven index of existing ClarNToon materials on an avatar hierarchy and its output folder.
    /// Only a complete GUID and, for sub-assets, a local file ID establish ownership.
    /// </summary>
    internal sealed class ClarNToonMaterialIndex
    {
        public readonly Dictionary<string, Material> BySourceKey = new Dictionary<string, Material>(StringComparer.OrdinalIgnoreCase);
        public readonly HashSet<string> UsedAssetPaths;

        public ClarNToonMaterialIndex(HashSet<string> sharedUsedPaths = null)
        {
            UsedAssetPaths = sharedUsedPaths ?? new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        }

        public void IndexAvatarAndFolder(GameObject root, string folder)
        {
            if (root != null)
            {
                foreach (var r in root.GetComponentsInChildren<Renderer>(true))
                {
                    if (r == null) continue;
                    foreach (var sm in r.sharedMaterials) IndexMaterial(sm);
                }
            }

            if (!string.IsNullOrEmpty(folder) && AssetDatabase.IsValidFolder(folder))
            {
                foreach (string guid in AssetDatabase.FindAssets("t:Material", new[] { folder }))
                {
                    string mp = AssetDatabase.GUIDToAssetPath(guid);
                    if (!string.IsNullOrEmpty(mp)) IndexMaterial(AssetDatabase.LoadAssetAtPath<Material>(mp));
                }
            }
        }

        public void IndexMaterial(Material m)
        {
            if (m == null || m.shader == null || !m.shader.name.Contains("ClarNToon")) return;

            string p = AssetDatabase.GetAssetPath(m)?.Replace('\\', '/') ?? "";
            if (!string.IsNullOrEmpty(p)) UsedAssetPaths.Add(p);

            string taggedKey = m.GetTag(ClarNToonAvatarTool.SourceGuidTagKey, false, "");
            if (!string.IsNullOrEmpty(taggedKey) && !BySourceKey.ContainsKey(taggedKey))
            {
                BySourceKey[taggedKey] = m;
            }
        }

        public bool TryFindProvenMatch(Material stockMat, out Material match)
        {
            match = null;
            if (stockMat == null) return false;

            string sKey = ClarNToonAvatarTool.ComputeSourceAssetKey(stockMat);
            if (!string.IsNullOrEmpty(sKey) && BySourceKey.TryGetValue(sKey, out Material byKey) && byKey != null)
            {
                match = byKey;
                return true;
            }
            return false;
        }
    }
}
#endif
