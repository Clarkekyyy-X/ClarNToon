#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.Rendering;
using UnityEngine;
using UnityEngine.Rendering;

namespace lilToon
{
    public sealed class ClarNToonConversionReport
    {
        public int ConvertedMaterialCount;
        public int MigratedMaterialCount;
        public int MigratedPropertyCount;
        internal bool ApplyStyleOnImport;
        public int PreservedExistingClarNToonCount;
        public int DisabledFakeShadowCount;
        public readonly List<string> SkippedSpecialMaterials = new List<string>();
        public readonly Dictionary<Material, Material> MaterialMap = new Dictionary<Material, Material>();
        public readonly HashSet<Material> NewlyConvertedMaterials = new HashSet<Material>();
        public readonly List<AnimationClip> AffectedAnimationClips = new List<AnimationClip>();
        public int AffectedClipKeyframeCount;
        public int RemappedAnimationClipCount;
        public int RemappedControllerCount;
        public int RemainingSwapClipCount;
        public string OutputFolder;
        public string ClonedAnimationFolder;
    }

    /// <summary>
    /// ClarNToon production user-facing Avatar material conversion, UV7 hair batch baking,
    /// shader mapping, and 16-shader compilation verification.
    /// Animation material-swap remapping lives in ClarNToonAnimationRemapper; Health Check lives in ClarNToonAvatarHealthCheck.
    /// Zero dependency on any commercial avatar, Bakery, or VRChat SDK.
    /// </summary>
    public static class ClarNToonAvatarTool
    {
        private const string DefaultClonedMatFolder = "Assets/ClarNToon_Materials";
        internal const string SourceGuidTagKey = "ClarNToonSourceGuid";
        internal const string SourceNameTagKey = "ClarNToonSourceName";

        public static void ClearWorldGIGlobals()
        {
            Shader.SetGlobalFloat("_UdonClarGI_Enabled", 0f);
            Shader.SetGlobalFloat("_UdonClarGI_UseTex", 0f);
            Shader.SetGlobalFloat("_UdonClarGI_ProbeBlend", 0f);
            Shader.SetGlobalFloat("_UdonClarGI_CapsuleCount", 0f);
            Shader.SetGlobalTexture("_UdonClarGI_SH_Tex", Texture2D.blackTexture);
            Shader.SetGlobalFloat("_UdonLightVolumeEnabled", 0f);
            Shader.SetGlobalFloat("_UdonPointLightVolumeCount", 0f);
            Shader.SetGlobalFloat("_Udon_LTCGI_GlobalEnable", 0f);
            Shader.SetGlobalInt("_Udon_LTCGI_ScreenCount", 0);
        }

        //----------------------------------------------------------------------------------------------------------------------
        // Menu Items for User One-Click Workflow
        //----------------------------------------------------------------------------------------------------------------------
        [MenuItem("ClarNToon/一键转换选中角色", false, 10)]
        public static void ConvertSelectedAvatarToClarNToon() => ConvertSelected(false);

        [MenuItem("ClarNToon/转换并为新 lilToon 材质应用均衡风格", false, 11)]
        private static void ConvertStyled() => ConvertSelected(true);

        private static void ConvertSelected(bool applyStyle)
        {
            GameObject go = Selection.activeGameObject;
            if (go == null)
            {
                EditorUtility.DisplayDialog("ClarNToon", "请先在 Hierarchy 中选中一个角色根节点。", "确定");
                return;
            }

            Undo.IncrementCurrentGroup();
            int group = Undo.GetCurrentGroup();
            Undo.SetCurrentGroupName("Convert Avatar Materials to ClarNToon");
            string targetFolder = BuildAvatarMaterialFolder(go);
            ClarNToonConversionReport report = ConvertAvatarHierarchyToClarNToonWithReport(
                go, targetFolder, highQuality: true, cloneMaterials: true, applyStyle: applyStyle);
            int bakedHairCount = applyStyle && report.NewlyConvertedMaterials.Count > 0
                ? BakeHairUV7ForAvatar(go, skipAlreadyBaked: true, newlyConvertedMaterials: report.NewlyConvertedMaterials) : 0;

            if (report.AffectedAnimationClips.Count > 0)
            {
                bool remapNow = EditorUtility.DisplayDialog(
                    "检测到换装/切材质动画",
                    $"检测到该角色的 Animator / FX 控制器中有 {report.AffectedAnimationClips.Count} 个动画剪辑（{report.AffectedClipKeyframeCount} 个关键帧）引用了被转换的原版材质。\n\n" +
                    $"如果不重映射，播放这些动画时材质会切回源材质。\n\n" +
                    $"是否无损复制受影响动画与原生 AnimatorController 副本到「{targetFolder}/Animations」并自动重映射到 ClarNToon 材质？（兼容 VRChat FX Playable Layers，绝不修改原始动画与控制器）",
                    "无损重映射动画（推荐）", "暂不处理");
                if (remapNow)
                {
                    ClarNToonAnimationRemapper.RemapAvatarAnimationsNonDestructive(go, report.MaterialMap, targetFolder + "/Animations", report);
                }
            }

            Undo.CollapseUndoOperations(group);
            AssetDatabase.SaveAssets();
            SceneView.RepaintAll();

            string preservedLine = report.PreservedExistingClarNToonCount > 0
                ? $"• 已原样保留先前调好的 ClarNToon 材质：{report.PreservedExistingClarNToonCount} 个（不重置参数）\n"
                : "";
            string skippedLine = report.SkippedSpecialMaterials.Count > 0
                ? $"• 已保留未转换的特殊 lilToon 材质（Fur/Gem/Refraction/Multi/Tessellation/Overlay/OutlineOnly）：{report.SkippedSpecialMaterials.Count} 个（{string.Join("、", report.SkippedSpecialMaterials.Take(4))}{(report.SkippedSpecialMaterials.Count > 4 ? "…" : "")}）\n"
                : "";
            string animLine = report.RemappedAnimationClipCount > 0
                ? $"• 已无损重映射换装动画：{report.RemappedAnimationClipCount} 个剪辑（输出至 {report.ClonedAnimationFolder}）\n"
                : "";
            if (report.RemainingSwapClipCount > 0)
                animLine += $"• 仍有 {report.RemainingSwapClipCount} 个换装动画引用原材质，请在上传体检中复查。\n";

            Debug.Log($"[ClarNToon] 已完成一键转换：{go.name}（目录 {targetFolder}，新转 {report.ConvertedMaterialCount} 个，保留已有 ClarNToon {report.PreservedExistingClarNToonCount} 个，跳过特殊材质 {report.SkippedSpecialMaterials.Count} 个，烘焙头发 UV7：{bakedHairCount} 个，受影响动画：{report.AffectedAnimationClips.Count} 个，已重映射：{report.RemappedAnimationClipCount} 个）");
            EditorUtility.DisplayDialog(
                "ClarNToon 一键转换完成",
                $"角色「{go.name}」已完成转换（源材质、原动画与原控制器均未修改）：\n\n" +
                $"• 新材质目录：{targetFolder}\n" +
                $"• 新转换 {report.ConvertedMaterialCount} 个，其中旧版迁移 {report.MigratedMaterialCount} 个\n" +
                preservedLine +
                $"• 自动烘焙 UV7 球形法线头发网格：{bakedHairCount} 个\n" +
                skippedLine +
                animLine +
                $"\n接下来可点击菜单「ClarNToon / ClarNToon」选风格或做 VRChat 上传前体检。",
                "好的");
        }

        // This is the only compatibility boundary. No reference to the source assembly.
        private const string LegacyRoot = "NaToon";
        private const string LegacyPrefix = "_Na";
        private static readonly HashSet<string> LegacyModes = new HashSet<string>(StringComparer.Ordinal)
        {
            "Cutout", "CutoutOutline", "OpaqueOutline", "Transparent", "TransparentOutline",
            "OnePassTransparent", "OnePassTransparentOutline", "TwoPassTransparent", "TwoPassTransparentOutline"
        };

        internal static bool IsLegacyShader(Shader shader)
        {
            if (!shader) return false;
            const string prefix = "Hidden/" + LegacyRoot + "/";
            return shader.name == LegacyRoot || (shader.name.StartsWith(prefix, StringComparison.Ordinal)
                && LegacyModes.Contains(shader.name.Substring(prefix.Length)));
        }

        internal static bool HasConvertibleMaterials(GameObject root)
        {
            return root && root.GetComponentsInChildren<Renderer>(true).Any(r =>
                r.sharedMaterials.Any(m => ClarNToonMaterialOwnership.ClassifySourceMaterial(m)
                    == ClarNToonMaterialEligibility.ConvertibleSource));
        }

        // Rename entries on the clone. Reading a saved Color through the material API
        // and writing it back in Linear projects can lose bits during sRGB conversion.
        private static HashSet<string> RenameSavedProperties(Material clone, Shader original)
        {
            var renamed = new HashSet<string>(StringComparer.Ordinal);
            using (var serialized = new SerializedObject(clone))
            {
                foreach (string field in new[] { "m_Floats", "m_Ints", "m_Colors", "m_TexEnvs" })
                {
                    var entries = serialized.FindProperty("m_SavedProperties." + field);
                    if (entries == null || !entries.isArray) continue;
                    var keys = new Dictionary<string, string>(StringComparer.Ordinal);
                    for (int i = 0; i < entries.arraySize; ++i)
                    {
                        string from = entries.GetArrayElementAtIndex(i).FindPropertyRelative("first").stringValue;
                        if (!from.StartsWith(LegacyPrefix, StringComparison.Ordinal) || original.FindPropertyIndex(from) < 0) continue;
                        string to = "_Clar" + from.Substring(LegacyPrefix.Length);
                        if (!clone.HasProperty(to)) continue;
                        keys[from] = to;
                        renamed.Add(to);
                    }
                    // Changing shaders can also insert defaults for the new names.
                    for (int i = entries.arraySize - 1; i >= 0; --i)
                    {
                        var key = entries.GetArrayElementAtIndex(i).FindPropertyRelative("first");
                        if (keys.TryGetValue(key.stringValue, out string to)) key.stringValue = to;
                        else if (renamed.Contains(key.stringValue)) entries.DeleteArrayElementAtIndex(i);
                    }
                }
                serialized.ApplyModifiedPropertiesWithoutUndo();
            }
            return renamed;
        }

        private static int CopyLegacyProperties(Material source, Material destination)
        {
            int copied = 0;
            Shader shader = source.shader;
            var renamed = RenameSavedProperties(destination, shader);
            for (int i = 0; i < shader.GetPropertyCount(); ++i)
            {
                string from = shader.GetPropertyName(i);
                if (!from.StartsWith(LegacyPrefix, StringComparison.Ordinal)) continue;
                string to = "_Clar" + from.Substring(LegacyPrefix.Length);
                int target = destination.shader.FindPropertyIndex(to);
                if (target < 0 || shader.GetPropertyType(i) != destination.shader.GetPropertyType(target))
                    throw new InvalidOperationException($"Unsupported legacy property {from}");
                if (renamed.Contains(to)) { copied++; continue; }
                switch (shader.GetPropertyType(i))
                {
                    case ShaderPropertyType.Texture:
                        destination.SetTexture(to, source.GetTexture(from));
                        destination.SetTextureScale(to, source.GetTextureScale(from));
                        destination.SetTextureOffset(to, source.GetTextureOffset(from));
                        break;
                    case ShaderPropertyType.Vector: destination.SetVector(to, source.GetVector(from)); break;
                    case ShaderPropertyType.Color: destination.SetColor(to, source.GetColor(from)); break;
                    case ShaderPropertyType.Int: destination.SetInteger(to, source.GetInteger(from)); break;
                    default: destination.SetFloat(to, source.GetFloat(from)); break;
                }
                copied++;
            }
            string role = source.GetTag(LegacyRoot + "Role", false, "");
            if (role.Length != 0) destination.SetOverrideTag("ClarNToonRole", role);
            // Keep the role but break the predecessor's ownership chain on
            // this clone. Restore must return to the immediate source asset.
            foreach (string suffix in new[] { "Role", "SourceGuid", "SourceName" })
                destination.SetOverrideTag(LegacyRoot + suffix, "");
            return copied;
        }

        [MenuItem("ClarNToon/还原选中角色的原材质", false, 12)]
        private static void RestoreSelected()
        {
            int count = RestoreOriginalMaterials(Selection.activeGameObject);
            EditorUtility.DisplayDialog("ClarNToon", $"已还原 {count} 个材质槽。副本保留在项目中。", "确定");
        }

        public static int RestoreOriginalMaterials(GameObject root)
        {
            if (!root) return 0;
            Undo.IncrementCurrentGroup();
            int group = Undo.GetCurrentGroup();
            int count = 0;
            foreach (var renderer in root.GetComponentsInChildren<Renderer>(true))
            {
                var slots = renderer.sharedMaterials;
                bool changed = false;
                for (int i = 0; i < slots.Length; i++)
                {
                    Material original = slots[i] ? FindOriginalMaterial(slots[i]) : null;
                    if (!original) continue;
                    slots[i] = original;
                    changed = true;
                    count++;
                }
                if (!changed) continue;
                Undo.RecordObject(renderer, "Restore Original Materials");
                renderer.sharedMaterials = slots;
                PrefabUtility.RecordPrefabInstancePropertyModifications(renderer);
                EditorUtility.SetDirty(renderer);
            }
            Undo.CollapseUndoOperations(group);
            return count;
        }

        [MenuItem("ClarNToon/诊断/验证 Shader 编译", false, 90)]
        public static void MenuVerifyClarNToonShaders()
        {
            int errors, warnings;
            int total = VerifyClarNToonShaders(out errors, out warnings);
            EditorUtility.DisplayDialog(
                "ClarNToon Shader 编译体检",
                $"共检查 {total} 个 ClarNToon 着色器：\n• 编译错误：{errors}\n• 编译警告：{warnings}\n\n详细信息已输出至 Unity Console。",
                "确定");
        }

        public static string BuildAvatarMaterialFolder(GameObject root)
        {
            if (root != null)
            {
                // If this avatar already holds converted ClarNToon materials under DefaultClonedMatFolder, reuse its exact folder!
                string normDefault = DefaultClonedMatFolder + "/";
                foreach (var r in root.GetComponentsInChildren<Renderer>(true))
                {
                    if (r == null) continue;
                    foreach (var m in r.sharedMaterials)
                    {
                        if (m == null || m.shader == null || !m.shader.name.Contains("ClarNToon")) continue;
                        string p = AssetDatabase.GetAssetPath(m)?.Replace('\\', '/') ?? "";
                        if (p.StartsWith(normDefault, StringComparison.OrdinalIgnoreCase))
                        {
                            string dir = Path.GetDirectoryName(p)?.Replace('\\', '/');
                            if (!string.IsNullOrEmpty(dir)) return dir;
                        }
                    }
                }
            }

            string safeName = SanitizeAssetName(root != null ? root.name : "Avatar");
            string baseFolder = DefaultClonedMatFolder + "/" + safeName;
            // Prevent a second avatar with the same root GameObject name from overwriting an existing avatar's tuned materials!
            if (AssetDatabase.IsValidFolder(baseFolder))
            {
                string[] existingMats = AssetDatabase.FindAssets("t:Material", new[] { baseFolder });
                if (existingMats != null && existingMats.Length > 0)
                {
                    return AssetDatabase.GenerateUniqueAssetPath(baseFolder);
                }
            }
            return baseFolder;
        }

        //----------------------------------------------------------------------------------------------------------------------
        // Shader Classification & Mapping (Self-Contained — Zero Dependency on lilShaderUtils!)
        //----------------------------------------------------------------------------------------------------------------------
        public static bool IsUnsupportedSpecialLilToonShader(Shader src)
        {
            if (src == null) return false;
            string lower = src.name.ToLowerInvariant();
            if (!lower.Contains("liltoon")) return false;
            if (lower.Contains("clarntoon") || lower.Contains("fakeshadow")) return false;
            return lower.Contains("fur") || lower.Contains("gem") || lower.Contains("refraction") ||
                   lower.Contains("multi") || lower.Contains("tessellation") || lower.Contains("overlay") ||
                   lower.Contains("outlineonly") || lower.Contains("lite");
        }

        public static Shader MapToClarNToonShader(Shader src)
        {
            if (src == null) return Shader.Find("ClarNToon");
            string name = src.name;
            if (name.Contains("ClarNToon") || name.Contains("FakeShadow")) return src;
            if (IsUnsupportedSpecialLilToonShader(src)) return src;

            string targetName = TargetShaderName(src);
            if (targetName == null) return src;

            Shader dst = Shader.Find(targetName);
            if (dst == null)
            {
                Debug.LogError("[ClarNToon] Could not find shader: " + targetName);
                return src;
            }
            return dst;
        }

        // Match complete shader names. Third-party forks can contain the
        // stock name but have incompatible fields or pass layouts.
        internal static string TargetShaderName(Shader shader)
        {
            if (!shader) return null;
            string name = shader.name;
            if (name == "lilToon" || name == LegacyRoot) return "ClarNToon";
            const string stock = "Hidden/lilToon";
            if (IsLegacyShader(shader)) return "Hidden/ClarNToon/" + name.Substring(("Hidden/" + LegacyRoot + "/").Length);
            if (!name.StartsWith(stock, StringComparison.Ordinal)) return null;
            string mode = name.Substring(stock.Length);
            if (mode == "Outline") mode = "OpaqueOutline";
            return LegacyModes.Contains(mode) ? "Hidden/ClarNToon/" + mode : null;
        }

        //----------------------------------------------------------------------------------------------------------------------
        // Avatar Hierarchy Conversion & Single-Material Conversion
        //----------------------------------------------------------------------------------------------------------------------
        public static void ConvertAvatarHierarchyToClarNToon(GameObject root, string matSaveFolder, bool highQuality, bool cloneMaterials)
        {
            ConvertAvatarHierarchyToClarNToonWithReport(root, matSaveFolder, highQuality, cloneMaterials, autoRemapAnimations: false);
        }

        public static ClarNToonConversionReport ConvertAvatarHierarchyToClarNToonWithReport(
            GameObject root,
            string matSaveFolder,
            bool highQuality,
            bool cloneMaterials,
            bool autoRemapAnimations = false, bool applyStyle = false)
        {
            if (string.IsNullOrEmpty(matSaveFolder) && root != null)
            {
                matSaveFolder = BuildAvatarMaterialFolder(root);
            }
            var report = new ClarNToonConversionReport { OutputFolder = matSaveFolder, ApplyStyleOnImport = applyStyle };
            if (root == null) return report;
            // A legacy migration always needs two distinct materials for typed reads.
            if (!cloneMaterials && root.GetComponentsInChildren<Renderer>(true).Any(r =>
                r.sharedMaterials.Any(m => m && IsLegacyShader(m.shader)))) cloneMaterials = true;
            if (cloneMaterials) EnsureAssetFolder(matSaveFolder);

            var matCache = report.MaterialMap;
            var usedAssetPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var skippedSet = new HashSet<Material>();
            var preservedSet = new HashSet<Material>();
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            const int faceStencilRef = 86;

            // Pre-pass: index every proven existing ClarNToon material on the avatar AND in matSaveFolder
            // so hierarchy order can NEVER let a newly added stock accessory overwrite an existing tuned ClarNToon material.
            var materialIndex = new ClarNToonMaterialIndex(usedAssetPaths);
            materialIndex.IndexAvatarAndFolder(root, cloneMaterials ? matSaveFolder : null);

            foreach (var r in renderers)
            {
                var mats = r.sharedMaterials;
                bool changed = false;

                for (int i = 0; i < mats.Length; i++)
                {
                    Material srcMat = mats[i];
                    if (srcMat == null || srcMat.shader == null) continue;

                    ClarNToonMaterialEligibility eligibility = ClarNToonMaterialOwnership.ClassifySourceMaterial(srcMat);

                    // Preserve already-converted ClarNToon materials untouched so adding a new stock lilToon accessory
                    // and re-running one-click conversion NEVER resets the user's previously tuned materials!
                    if (eligibility == ClarNToonMaterialEligibility.AlreadyClarNToon)
                    {
                        materialIndex.IndexMaterial(srcMat);
                        matCache[srcMat] = srcMat;
                        if (preservedSet.Add(srcMat)) report.PreservedExistingClarNToonCount++;
                        continue;
                    }

                    // Always check current source shader eligibility BEFORE attempting clone reuse so a source material
                    // that was later switched to a special shader (Fur/Gem/Refraction/etc.) is skipped, not downgraded!
                    if (eligibility == ClarNToonMaterialEligibility.UnsupportedSpecial)
                    {
                        if (skippedSet.Add(srcMat))
                        {
                            string entry = $"{srcMat.name} ({srcMat.shader.name})";
                            report.SkippedSpecialMaterials.Add(entry);
                            Debug.LogWarning($"[ClarNToon] 跳过特殊 lilToon 材质以避免特征丢失：{entry}");
                        }
                        continue;
                    }

                    if (eligibility == ClarNToonMaterialEligibility.NonLilToon) continue;

                    // If an already-tuned ClarNToon clone for this exact convertible lilToon source already exists,
                    // reuse it directly instead of overwriting its tuned parameters with defaults!
                    if (eligibility == ClarNToonMaterialEligibility.ConvertibleSource &&
                        cloneMaterials &&
                        materialIndex.TryFindProvenMatch(srcMat, out Material reusedTuned) &&
                        reusedTuned != null)
                    {
                        matCache[srcMat] = reusedTuned;
                        if (preservedSet.Add(reusedTuned)) report.PreservedExistingClarNToonCount++;
                        if (reusedTuned != srcMat)
                        {
                            mats[i] = reusedTuned;
                            changed = true;
                        }
                        continue;
                    }

                    Material converted = ConvertSingleMaterialIfSupported(
                        srcMat, matSaveFolder, highQuality, cloneMaterials, faceStencilRef,
                        matCache, usedAssetPaths, skippedSet, report);
                    if (converted != null)
                    {
                        materialIndex.IndexMaterial(converted);
                        if (converted != srcMat)
                        {
                            mats[i] = converted;
                            changed = true;
                        }
                    }
                }

                if (changed)
                {
                    Undo.RecordObject(r, "Assign ClarNToon Materials");
                    r.sharedMaterials = mats;
                    EditorUtility.SetDirty(r);
                    PrefabUtility.RecordPrefabInstancePropertyModifications(r);
                }
            }

            // Wait until every slot has been converted. Never remove the original shadow
            // on a hair-only avatar, an invalid receiver, or an unresolved draw-order conflict.
            if (applyStyle && cloneMaterials && renderers.Any(r => r.sharedMaterials.Any(IsLilToonFakeShadowMaterial)))
            {
                var current = renderers.Where(r => r.enabled && r.gameObject.activeInHierarchy)
                    .SelectMany(r => r.sharedMaterials).Where(m => m != null && m.HasProperty("_ClarUseHairShadow")).Distinct().ToList();
                var hair = current.Where(m => ClarNToonStylePresets.DetectRole(m) == ClarNToonMaterialRole.Hair).ToList();
                var face = current.Where(m => ClarNToonStylePresets.DetectRole(m) == ClarNToonMaterialRole.Face).ToList();
                var check = ClarNToonAvatarHealthCheck.RunAvatarHealthCheck(null, current, hair, face);
                if (check.CanReplaceFakeShadow)
                    DisableFakeShadowMaterialsNonDestructively(root,
                        renderers.SelectMany(r => r.sharedMaterials).Where(IsActiveFakeShadow), report, usedAssetPaths);
            }

            // Scan Animator / VRCAvatarDescriptor AnimationClips for material-swap curves (strictly read-only;
            // RemapAvatarAnimationsNonDestructive converts any unmapped stock materials AFTER indexing existing tuned clones!)
            ClarNToonAnimationRemapper.ScanAnimationMaterialReferences(
                root, matSaveFolder, highQuality, cloneMaterials, faceStencilRef,
                matCache, usedAssetPaths, skippedSet, report, convertUnmappedMaterials: false);

            report.RemainingSwapClipCount = report.AffectedAnimationClips.Count;
            if (autoRemapAnimations && report.AffectedAnimationClips.Count > 0 && cloneMaterials)
            {
                ClarNToonAnimationRemapper.RemapAvatarAnimationsNonDestructive(root, matCache, matSaveFolder + "/Animations", report);
            }

            return report;
        }

        /// <summary>
        /// Returns a globally unique source asset key. Standalone assets use their GUID (backward-compatible with
        /// existing ClarNToonSourceGuid tags); embedded sub-assets (such as FBX-embedded materials) append ":localId"
        /// so multiple sub-assets inside the same FBX never collide during animation remapping.
        /// </summary>
        internal static string ComputeSourceAssetKey(UnityEngine.Object asset)
        {
            if (asset == null) return "";
            if (AssetDatabase.TryGetGUIDAndLocalFileIdentifier(asset, out string guid, out long localId) && !string.IsNullOrEmpty(guid))
            {
                if (!AssetDatabase.IsMainAsset(asset) && localId != 0)
                {
                    return $"{guid}:{localId}";
                }
                return guid;
            }
            string assetPath = AssetDatabase.GetAssetPath(asset);
            return !string.IsNullOrEmpty(assetPath) ? AssetDatabase.AssetPathToGUID(assetPath) : "";
        }

        internal static bool HasSavedSceneOrPrefabReference(string assetPath)
        {
            // Called only on rebake / re-remap of a generated asset, not during UI polling.
            var containers = AssetDatabase.FindAssets("t:Prefab", new[] { "Assets" })
                .Concat(AssetDatabase.FindAssets("t:Scene", new[] { "Assets" }))
                .Select(AssetDatabase.GUIDToAssetPath).Where(p => p.EndsWith(".prefab") || p.EndsWith(".unity")).ToArray();
            return containers.Length > 0 && AssetDatabase.GetDependencies(containers, true).Contains(assetPath);
        }

        internal static Material FindOriginalMaterial(Material m)
        {
            string key = m.GetTag(SourceGuidTagKey, false, "");
            if (string.IsNullOrEmpty(key)) return null;
            string path = AssetDatabase.GUIDToAssetPath(key.Split(':')[0]);
            if (string.IsNullOrEmpty(path)) return null;
            return AssetDatabase.LoadAllAssetsAtPath(path).OfType<Material>().FirstOrDefault(src =>
                src != m && ComputeSourceAssetKey(src) == key &&
                (ClarNToonMaterialOwnership.ClassifySourceMaterial(src) == ClarNToonMaterialEligibility.ConvertibleSource ||
                 IsLilToonFakeShadowMaterial(src)));
        }

        internal static bool IsActiveFakeShadow(Material m)
        {
            return IsLilToonFakeShadowMaterial(m) && (m.HasProperty("_Invisible") || m.HasProperty("_ColorMask"))
                && (!m.HasProperty("_Invisible") || m.GetFloat("_Invisible") < 0.5f)
                && (!m.HasProperty("_ColorMask") || m.GetFloat("_ColorMask") > 0.5f);
        }

        internal static bool IsLilToonFakeShadowMaterial(Material mat)
        {
            if (mat == null || mat.shader == null) return false;
            string sName = mat.shader.name;
            return sName.Contains("lilToon") && (sName.Contains("FakeShadow") ||
                mat.name.IndexOf("FakeShadow", StringComparison.OrdinalIgnoreCase) >= 0);
        }

        internal static string ComputeShortSourceTag(UnityEngine.Object asset, string fallbackKey)
        {
            string sourceKey = ComputeSourceAssetKey(asset);
            if (!string.IsNullOrEmpty(sourceKey))
            {
                // Standalone asset GUID -> preserve exact 8-char GUID prefix for backward compatibility
                if (!sourceKey.Contains(":") && sourceKey.Length >= 8)
                {
                    return sourceKey.Substring(0, 8);
                }
                unchecked
                {
                    uint h = 2166136261u;
                    for (int i = 0; i < sourceKey.Length; i++)
                    {
                        h ^= sourceKey[i];
                        h *= 16777619u;
                    }
                    return h.ToString("x8");
                }
            }
            unchecked
            {
                int hash = 17;
                if (!string.IsNullOrEmpty(fallbackKey))
                {
                    for (int i = 0; i < fallbackKey.Length; i++) hash = hash * 31 + fallbackKey[i];
                }
                if (asset != null) hash = hash * 31 + asset.GetInstanceID();
                return (hash & 0x7FFFFFFF).ToString("x8");
            }
        }

        private static string ResolveUniqueMaterialOutputPath(
            string matSaveFolder,
            Material srcMat,
            string suffix,
            HashSet<string> usedAssetPaths,
            bool allowReuseOwnedSameSource = false)
        {
            string normFolder = matSaveFolder.Replace('\\', '/').TrimEnd('/');
            string srcPath = AssetDatabase.GetAssetPath(srcMat)?.Replace('\\', '/') ?? "";
            bool srcIsAlreadyConverted = srcMat != null && srcMat.shader != null && srcMat.shader.name.Contains("ClarNToon");
            if (srcIsAlreadyConverted &&
                !string.IsNullOrEmpty(srcPath) &&
                srcPath.StartsWith(normFolder + "/", StringComparison.OrdinalIgnoreCase) &&
                srcPath.EndsWith(suffix + ".mat", StringComparison.OrdinalIgnoreCase))
            {
                usedAssetPaths.Add(srcPath);
                return srcPath;
            }

            string baseName = SanitizeAssetName(srcMat.name);
            if (baseName.EndsWith(suffix, StringComparison.OrdinalIgnoreCase))
            {
                baseName = baseName.Substring(0, baseName.Length - suffix.Length);
            }
            string tag = ComputeShortSourceTag(srcMat, srcMat.name);
            string srcKey = ComputeSourceAssetKey(srcMat);

            bool IsSlotUsable(string path)
            {
                ClarNToonPathSlotStatus slot = ClarNToonMaterialOwnership.InspectMaterialOutputSlot(
                    path, srcMat, srcPath, srcKey, suffix, usedAssetPaths);
                if (slot == ClarNToonPathSlotStatus.Available) return true;
                return allowReuseOwnedSameSource && slot == ClarNToonPathSlotStatus.OwnedBySameSource;
            }

            string candidate = $"{normFolder}/{baseName}_{tag}{suffix}.mat";
            int dedupe = 2;
            while (!IsSlotUsable(candidate))
            {
                candidate = $"{normFolder}/{baseName}_{tag}_{dedupe}{suffix}.mat";
                dedupe++;
            }
            usedAssetPaths.Add(candidate);
            return candidate;
        }

        internal static Material ConvertSingleMaterialIfSupported(
            Material srcMat,
            string matSaveFolder,
            bool highQuality,
            bool cloneMaterials,
            int faceStencilRef,
            Dictionary<Material, Material> matCache,
            HashSet<string> usedAssetPaths,
            HashSet<Material> skippedSet,
            ClarNToonConversionReport report)
        {
            if (srcMat == null || srcMat.shader == null) return null;
            if (matCache.TryGetValue(srcMat, out Material cached)) return cached;

            string shaderName = srcMat.shader.name;
            ClarNToonMaterialEligibility eligibility = ClarNToonMaterialOwnership.ClassifySourceMaterial(srcMat);

            // Already ClarNToon -> preserve untouched!
            if (eligibility == ClarNToonMaterialEligibility.AlreadyClarNToon)
            {
                matCache[srcMat] = srcMat;
                return srcMat;
            }

            // Only the avatar-wide pass can establish that the replacement shadow works.
            if (eligibility == ClarNToonMaterialEligibility.FakeShadow) return null;

            // Preserve special lilToon shaders (Fur, Gem, Refraction, Multi, Tessellation, Overlay, OutlineOnly) untouched!
            if (eligibility == ClarNToonMaterialEligibility.UnsupportedSpecial)
            {
                if (skippedSet.Add(srcMat))
                {
                    string entry = $"{srcMat.name} ({shaderName})";
                    report.SkippedSpecialMaterials.Add(entry);
                    Debug.LogWarning($"[ClarNToon] 跳过特殊 lilToon 材质以避免特征丢失：{entry}");
                }
                return null;
            }

            if (eligibility != ClarNToonMaterialEligibility.ConvertibleSource) return null;

            Shader targetShader = MapToClarNToonShader(srcMat.shader);
            if (targetShader == null || !targetShader.name.Contains("ClarNToon"))
            {
                Debug.LogError($"[ClarNToon] 找不到与「{shaderName}」对应的 ClarNToon 着色器，已跳过材质「{srcMat.name}」以防写入错误参数。");
                return null;
            }

            Material dstMat = CloneOrReuseTargetMaterial(srcMat, matSaveFolder, cloneMaterials, usedAssetPaths);
            if (!cloneMaterials) Undo.RecordObject(dstMat, "Convert Material To ClarNToon");
            int savedQueue = lilMaterialUtils.GetTrueRenderQueue(srcMat);
            dstMat.shader = targetShader;
            dstMat.renderQueue = savedQueue;

            if (IsLegacyShader(srcMat.shader))
            {
                report.MigratedPropertyCount += CopyLegacyProperties(srcMat, dstMat);
                report.MigratedMaterialCount++;
            }
            else if (report.ApplyStyleOnImport)
                ApplyInitialClarNToonMaterialDefaults(dstMat, highQuality, faceStencilRef);
            else
                ClarNToonStylePresets.DisableAllClarNToonFeatures(dstMat, false, preserveStockBlend: true);

            string origSrcKey = ComputeSourceAssetKey(srcMat);
            if (!string.IsNullOrEmpty(origSrcKey))
            {
                dstMat.SetOverrideTag(SourceGuidTagKey, origSrcKey);
                dstMat.SetOverrideTag(SourceNameTagKey, srcMat.name);
            }

            EditorUtility.SetDirty(dstMat);
            matCache[srcMat] = dstMat;
            if (!IsLegacyShader(srcMat.shader)) report.NewlyConvertedMaterials.Add(dstMat);
            report.ConvertedMaterialCount++;
            return dstMat;
        }

        private static Material CreateDisabledFakeShadowClone(Material srcMat, string matSaveFolder,
            Dictionary<Material, Material> matCache, HashSet<string> usedAssetPaths, ClarNToonConversionReport report)
        {
            var hiddenMat = new Material(srcMat) { name = srcMat.name + "_DisabledForClarNToon" };
            if (hiddenMat.HasProperty("_Invisible"))   hiddenMat.SetFloat("_Invisible", 1f);
            if (hiddenMat.HasProperty("_ColorMask"))   hiddenMat.SetFloat("_ColorMask", 0f);
            if (hiddenMat.HasProperty("_ZWrite"))      hiddenMat.SetFloat("_ZWrite", 0f);
            if (hiddenMat.HasProperty("_StencilComp")) hiddenMat.SetFloat("_StencilComp", (float)CompareFunction.Never);
            if (hiddenMat.HasProperty("_Color"))
            {
                Color c = hiddenMat.GetColor("_Color");
                c.a = 0f;
                hiddenMat.SetColor("_Color", c);
            }

            string origSrcKey = ComputeSourceAssetKey(srcMat);
            if (!string.IsNullOrEmpty(origSrcKey))
            {
                hiddenMat.SetOverrideTag(SourceGuidTagKey, origSrcKey);
                hiddenMat.SetOverrideTag(SourceNameTagKey, srcMat.name);
            }
            string path = ResolveUniqueMaterialOutputPath(matSaveFolder, srcMat, "_DisabledForClarNToon", usedAssetPaths, allowReuseOwnedSameSource: false);
            AssetDatabase.CreateAsset(hiddenMat, path);
            if (AssetDatabase.LoadAssetAtPath<Material>(path) != hiddenMat) return null;
            EditorUtility.SetDirty(hiddenMat);
            matCache[srcMat] = hiddenMat;
            report.DisabledFakeShadowCount++;
            return hiddenMat;
        }

        internal static void DisableFakeShadowMaterialsNonDestructively(GameObject avatarRoot, IEnumerable<Material> activeFakeShadows,
            ClarNToonConversionReport report = null, HashSet<string> usedAssetPaths = null)
        {
            if (avatarRoot == null || activeFakeShadows == null) return;
            var targets = new HashSet<Material>(activeFakeShadows.Where(IsActiveFakeShadow));
            if (targets.Count == 0) return;

            string matSaveFolder = report?.OutputFolder ?? BuildAvatarMaterialFolder(avatarRoot);
            EnsureAssetFolder(matSaveFolder);
            report ??= new ClarNToonConversionReport { OutputFolder = matSaveFolder };
            var matCache = report.MaterialMap;
            usedAssetPaths ??= new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var r in avatarRoot.GetComponentsInChildren<Renderer>(true))
            {
                if (r == null) continue;
                var mats = r.sharedMaterials;
                bool changed = false;
                for (int i = 0; i < mats.Length; i++)
                {
                    Material srcMat = mats[i];
                    if (srcMat == null || !targets.Contains(srcMat)) continue;

                    if (!matCache.TryGetValue(srcMat, out Material disabledMat))
                        disabledMat = CreateDisabledFakeShadowClone(srcMat, matSaveFolder, matCache, usedAssetPaths, report);

                    if (disabledMat != null && disabledMat != srcMat)
                    {
                        mats[i] = disabledMat;
                        changed = true;
                    }
                }

                if (changed)
                {
                    Undo.RecordObject(r, "Replace Legacy FakeShadow With Disabled Clone");
                    r.sharedMaterials = mats;
                    EditorUtility.SetDirty(r);
                    PrefabUtility.RecordPrefabInstancePropertyModifications(r);
                }
            }
        }

        private static Material CloneOrReuseTargetMaterial(
            Material srcMat,
            string matSaveFolder,
            bool cloneMaterials,
            HashSet<string> usedAssetPaths)
        {
            if (!cloneMaterials) return srcMat;

            // Never overwrite ANY pre-existing disk asset when creating a new clone:
            // already-owned same-source ClarNToon clones are reused untouched upfront via ClarNToonMaterialIndex.
            string path = ResolveUniqueMaterialOutputPath(matSaveFolder, srcMat, "_ClarNToon", usedAssetPaths, allowReuseOwnedSameSource: false);
            Material dstMat = new Material(srcMat) { name = Path.GetFileNameWithoutExtension(path) };
            AssetDatabase.CreateAsset(dstMat, path);
            return AssetDatabase.LoadAssetAtPath<Material>(path);
        }

        private static void ApplyInitialClarNToonMaterialDefaults(Material dstMat, bool highQuality, int faceStencilRef)
        {
            ClarNToonMaterialRole role = ClarNToonStylePresets.DetectRole(dstMat);
            bool isFace = role == ClarNToonMaterialRole.Face;
            bool isSkin = role == ClarNToonMaterialRole.Skin;
            bool isFaceEffect = role == ClarNToonMaterialRole.Effect;
            bool isHair = role == ClarNToonMaterialRole.Hair;
            bool isEye = role == ClarNToonMaterialRole.Eye;

            // Resolve both shadow modes before the style derives its shadow switches.
            dstMat.SetFloat("_ClarSoftShadowMode", (isFaceEffect || isEye) ? 0f : (highQuality ? 2f : 1f));
            // Some avatars share one Body material between the face and the rest of the skin.
            dstMat.SetFloat("_ClarUseSSCS", (isFace || isSkin || isFaceEffect || isEye) ? 0f : 1f);

            if (isFaceEffect)
            {
                ClarNToonStylePresets.ApplyMultiLightBlendMode(dstMat, enableMultiLight: false, recordUndo: false);
                dstMat.SetFloat("_ClarUseGTTonemap", 0f);
            }
            else
            {
                ClarNToonStylePresets.ApplyStylePreset(dstMat, ClarNToonStylePresetId.Balanced, role, recordUndo: false,
                    tonemapModeOverride: isEye ? 0 : 1, bloomGuardLimitOverride: 0.88f);
            }

            // 1. Dual-tier Soft Shadow (Eco=1, High=2)
            dstMat.SetFloat("_ClarSoftShadowRadius", highQuality ? 3.2f : 2.4f);
            dstMat.SetFloat("_ClarSoftShadowPenumbra", 0.75f);
            dstMat.SetFloat("_ClarSoftShadowBias", 0.004f);

            // 2. Screen-Space Contact Shadows (SSCS)
            dstMat.SetFloat("_ClarSSCSLength", isFace ? 0.045f : 0.07f);
            dstMat.SetFloat("_ClarSSCSThickness", 0.028f);
            dstMat.SetFloat("_ClarSSCSStrength", isFace ? 0.50f : 0.72f);
            dstMat.SetFloat("_ClarSSCSBias", 0.0028f);

            // 3. Screen-Space Equal-Width Rim Light
            bool preserveRim = ClarNToonStylePresets.PreserveStockRim(dstMat, role);
            dstMat.SetFloat("_ClarProtectHighlights", (isEye || isFace || preserveRim) ? 1f : 0f);
            dstMat.SetFloat("_ClarUseSSRim", (isFaceEffect || isEye || preserveRim) ? 0f : 1f);
            if (!isFaceEffect && !isEye && !preserveRim && dstMat.HasProperty("_UseRim") && dstMat.GetFloat("_UseRim") > 0.5f
                && (!dstMat.HasProperty("_RimBlendMode") || Mathf.RoundToInt(dstMat.GetFloat("_RimBlendMode")) == 1))
            {
                dstMat.SetFloat("_UseRim", 0f);
            }
            dstMat.SetColor("_ClarSSRimColor", isFace
                ? new Color(1.02f, 0.96f, 0.94f, 0.60f)
                : new Color(1.00f, 0.99f, 1.02f, 0.78f));
            dstMat.SetFloat("_ClarSSRimWidth", isFace ? 1.8f : 3.2f);
            dstMat.SetFloat("_ClarSSRimThreshold", 0.045f);
            dstMat.SetFloat("_ClarSSRimSoftness", 0.055f);
            dstMat.SetFloat("_ClarSSRimLightDirWeight", 0.80f);
            dstMat.SetFloat("_ClarSSRimFresnelMask", isFace ? 0.55f : 0.35f);
            dstMat.SetFloat("_ClarSSRimShadowMask", 0.25f);
            dstMat.SetFloat("_ClarSSRimEnableLighting", 0.72f);
            dstMat.SetFloat("_ClarSSRimFallbackFresnel", 1f);

            // 4. World-Space Stencil Face Hair Cast Shadow
            if (isFace)
            {
                if (ClarNToonAvatarHealthCheck.IsStencilHairShadowFaceCandidate(dstMat, faceStencilRef))
                {
                    dstMat.SetFloat("_StencilRef", faceStencilRef);
                    dstMat.SetFloat("_StencilComp", (float)CompareFunction.Always);
                    dstMat.SetFloat("_StencilPass", (float)StencilOp.Replace);
                }
                dstMat.SetFloat("_ClarUseHairShadow", 0f);
                if (dstMat.HasProperty("_ShadowReceive")) dstMat.SetFloat("_ShadowReceive", 0.50f);
            }
            else if (isHair)
            {
                dstMat.SetFloat("_ClarUseHairShadow", 1f);
                dstMat.SetFloat("_ClarHairShadowStencilRef", faceStencilRef);
                dstMat.SetColor("_ClarHairShadowColor", new Color(0.76f, 0.60f, 0.64f, 0.68f));
                dstMat.SetVector("_ClarHairShadowOffset", new Vector4(0.011f, 0.013f, 0.0f, 0.0f));
                dstMat.SetFloat("_ClarHairShadowLightFollow", 0.88f);
                dstMat.SetFloat("_ClarHairShadowDepthBias", 0.006f);
                dstMat.SetFloat("_ClarHairShadowCutoff", 0.05f);
                dstMat.SetFloat("_ClarHairShadowUpClamp", 0.65f);
            }
            else
            {
                dstMat.SetFloat("_ClarUseHairShadow", 0f);
            }

            // 5. Real-Time Global Illumination & Multi-Light Interaction
            dstMat.SetFloat("_ClarUseRealtimeGI", isFaceEffect ? 0f : 1f);
            dstMat.SetFloat("_ClarWorldLightMatch", isFaceEffect ? 0f : 0.78f);
            dstMat.SetFloat("_ClarDarkShadowLift", isFaceEffect ? 0f : 0.38f);
            dstMat.SetFloat("_ClarGIStrength", 0.85f);
            dstMat.SetFloat("_ClarGIShadowBounce", 0.70f);
            dstMat.SetFloat("_ClarGIFaceCleanliness", isFace ? 0.76f : (isSkin ? 0.42f : 0.18f));
            dstMat.SetFloat("_ClarGIRimCoupling", 0.80f);
            dstMat.SetFloat("_ClarGIHairShadowCoupling", 0.60f);
            dstMat.SetFloat("_ClarUseLTCGI", isFaceEffect ? 0f : 1f);
            dstMat.SetFloat("_ClarLTCGIDiffuseStr", 0.85f);
            dstMat.SetFloat("_ClarLTCGISpecStr", isFace ? 0.35f : 0.65f);
            dstMat.SetFloat("_ClarLTCGIRoughness", role == ClarNToonMaterialRole.MetalHard ? 0.22f : 0.38f);
            dstMat.SetFloat("_ClarUseIBL", 0f);
        }

        //----------------------------------------------------------------------------------------------------------------------
        // Public Compatibility Forwarding Delegates (Implementation owned by ClarNToonAnimationRemapper)
        //----------------------------------------------------------------------------------------------------------------------
        public static List<AnimationClip> FindMaterialSwapClipsRevertingToStock(GameObject root)
            => ClarNToonAnimationRemapper.FindMaterialSwapClipsRevertingToStock(root);

        public static ClarNToonConversionReport RemapRevertingSwapAnimationsOnly(GameObject root, string targetFolder = null)
            => ClarNToonAnimationRemapper.RemapRevertingSwapAnimationsOnly(root, targetFolder);

        public static int RemapAvatarAnimationsNonDestructive(
            GameObject root,
            Dictionary<Material, Material> matMap,
            string animSaveFolder,
            ClarNToonConversionReport report = null)
            => ClarNToonAnimationRemapper.RemapAvatarAnimationsNonDestructive(root, matMap, animSaveFolder, report);

        //----------------------------------------------------------------------------------------------------------------------
        // Hair UV7 Batch Baker, Asset Path Helpers & 16-Shader Compiler Verifier
        //----------------------------------------------------------------------------------------------------------------------
        public static int BakeHairUV7ForAvatar(GameObject root, bool skipAlreadyBaked = true)
        {
            if (root == null) return 0;
            return BakeHairUV7ForRenderers(root.GetComponentsInChildren<Renderer>(true), skipAlreadyBaked,
                preserveExplicitCustomMode: false, enableHairSpecOnBaked: true);
        }

        public static int BakeHairUV7ForAvatar(GameObject root, bool skipAlreadyBaked, HashSet<Material> newlyConvertedMaterials)
        {
            if (root == null) return 0;
            bool preserveExisting = newlyConvertedMaterials != null;
            return BakeHairUV7ForRenderers(
                root.GetComponentsInChildren<Renderer>(true),
                skipAlreadyBaked,
                preserveExplicitCustomMode: preserveExisting,
                forceEnableMaterials: newlyConvertedMaterials,
                enableHairSpecOnBaked: false);
        }

        public static int BakeHairUV7ForRenderers(
            IEnumerable<Renderer> renderers,
            bool skipAlreadyBaked = true,
            bool preserveExplicitCustomMode = true,
            HashSet<Material> forceEnableMaterials = null,
            bool enableHairSpecOnBaked = true)
        {
            if (renderers == null) return 0;
            int bakedCount = 0;
            var seen = new HashSet<Renderer>();
            foreach (var r in renderers)
            {
                if (r == null || !seen.Add(r)) continue;
                if (!ClarNToonStylePresets.IsHairRenderer(r)) continue;

                // When preserving explicit custom modes (e.g. re-running one-click convert after adding an unrelated accessory),
                // skip baking renderers whose existing ClarNToon hair materials explicitly opted out of UV7 hair specular.
                if (preserveExplicitCustomMode && !RendererHasMaterialEligibleForUV7Bake(r, forceEnableMaterials)) continue;

                Mesh mesh = ClarNToonHairNormalBaker.GetSharedMesh(r);
                if (mesh == null) continue;
                if (ClarNToonHairNormalBaker.HasUV7Conflict(r, mesh))
                {
                    // Auto would interpret unrelated UVs as normals. Only change fresh conversions.
                    if (forceEnableMaterials != null)
                        foreach (var m in r.sharedMaterials)
                            if (m != null && forceEnableMaterials.Contains(m) && m.HasProperty("_ClarHairNormalSource")
                                && ClarNToonStylePresets.DetectRole(m) == ClarNToonMaterialRole.Hair)
                            {
                                m.SetFloat("_ClarHairNormalSource", 2f);
                                EditorUtility.SetDirty(m);
                            }
                    Debug.LogWarning($"[ClarNToon] {r.name} 的 UV7 已被占用，跳过头发法线烘焙。", r);
                    continue;
                }
                if (skipAlreadyBaked && ClarNToonHairNormalBaker.HasBakedUV7SphericalNormals(mesh)) continue;

                string statusMsg;
                Mesh baked = ClarNToonHairNormalBaker.BakeRendererHairToUV7(
                    r,
                    ClarNToonHairBakeSourceMode.AutoHeadBoneSphere,
                    new Vector3(0f, 0.05f, 0f),
                    new Vector3(1.0f, 0.85f, 1.0f),
                    0.15f,
                    null,
                    null,
                    out statusMsg);
                if (baked != null)
                {
                    ClarNToonHairNormalBaker.ApplyBakedModeToHairMaterials(
                        r,
                        fallbackAllIfNoHairRole: false,
                        preserveExplicitCustomMode: preserveExplicitCustomMode,
                        forceEnableMaterials: forceEnableMaterials,
                        enableHairSpec: enableHairSpecOnBaked);
                    bakedCount++;
                }
            }
            return bakedCount;
        }

        private static bool RendererHasMaterialEligibleForUV7Bake(Renderer r, HashSet<Material> forceEnableMaterials)
        {
            if (r == null || r.sharedMaterials == null) return false;
            foreach (var m in r.sharedMaterials)
            {
                if (m == null || m.shader == null || !m.shader.name.Contains("ClarNToon")) continue;
                bool isHairMat = ClarNToonStylePresets.DetectRole(m) == ClarNToonMaterialRole.Hair
                              || (m.HasProperty("_ClarUseHairSpec") && m.GetFloat("_ClarUseHairSpec") > 0.5f);
                if (!isHairMat) continue;

                if (forceEnableMaterials != null && forceEnableMaterials.Contains(m)) return true;

                bool specOff = m.HasProperty("_ClarUseHairSpec") && m.GetFloat("_ClarUseHairSpec") <= 0.5f;
                bool nonUv7Src = m.HasProperty("_ClarHairNormalSource") && m.GetFloat("_ClarHairNormalSource") >= 1.5f;
                if (!specOff && !nonUv7Src) return true;
            }
            return false;
        }

        public static void EnsureAssetFolder(string assetPath)
        {
            if (string.IsNullOrEmpty(assetPath)) return;
            string[] parts = assetPath.Replace('\\', '/').Split('/');
            string current = parts[0];
            for (int i = 1; i < parts.Length; i++)
            {
                if (string.IsNullOrEmpty(parts[i])) continue;
                string next = current + "/" + parts[i];
                if (!AssetDatabase.IsValidFolder(next))
                {
                    AssetDatabase.CreateFolder(current, parts[i]);
                }
                current = next;
            }
        }

        public static string SanitizeAssetName(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "Avatar";
            string cleaned = raw;
            foreach (char c in Path.GetInvalidFileNameChars())
            {
                cleaned = cleaned.Replace(c, '_');
            }
            cleaned = cleaned.Replace('/', '_').Replace('\\', '_').Trim().Trim('.');
            return string.IsNullOrEmpty(cleaned) ? "Avatar" : cleaned;
        }

        public static void VerifyClarNToonShaders()
        {
            int errors, warnings;
            VerifyClarNToonShaders(out errors, out warnings);
        }

        public static int VerifyClarNToonShaders(out int errorCount, out int warnCount)
        {
            var shaderNames = new List<string>
            {
                "ClarNToon",
                "Hidden/ClarNToon/OpaqueOutline",
                "Hidden/ClarNToon/Cutout",
                "Hidden/ClarNToon/CutoutOutline",
                "Hidden/ClarNToon/Transparent",
                "Hidden/ClarNToon/TransparentOutline",
                "Hidden/ClarNToon/OnePassTransparent",
                "Hidden/ClarNToon/OnePassTransparentOutline",
                "Hidden/ClarNToon/TwoPassTransparent",
                "Hidden/ClarNToon/TwoPassTransparentOutline",
                "Hidden/cntpass_opaque",
                "Hidden/cntpass_cutout",
                "Hidden/cntpass_transparent"
            };

            // WorldGI shaders are optional for Avatar-only installs; verify them whenever WorldGI shaders are present.
            bool hasWorldGIShaders = AssetDatabase.FindAssets("ClarGI_ProbeToSH t:Shader").Length > 0;
            if (hasWorldGIShaders)
            {
                shaderNames.Add("Hidden/ClarNToon/ClarGI_ProbeToSH");
                shaderNames.Add("ClarNToon/World/ClarGI ProbeToSH (CustomRenderTexture)");
                shaderNames.Add("ClarNToon/World/ClarGI World Surface (Capsule AO + Bounce)");
            }

            errorCount = 0;
            warnCount = 0;
            foreach (string sName in shaderNames)
            {
                Shader s = Shader.Find(sName);
                if (s == null)
                {
                    Debug.LogError("[ClarNToon-Verify] MISSING SHADER: " + sName);
                    errorCount++;
                    continue;
                }
                var msgs = ShaderUtil.GetShaderMessages(s);
                int sErr = msgs.Count(m => m.severity == ShaderCompilerMessageSeverity.Error);
                int sWarn = msgs.Count(m => m.severity == ShaderCompilerMessageSeverity.Warning);
                warnCount += sWarn;
                if (sErr > 0 || sWarn > 0)
                {
                    errorCount += sErr;
                    foreach (var m in msgs)
                    {
                        Debug.Log($"[ClarNToon-Verify] {m.severity} in {sName} ({m.file}:{m.line}): {m.message} | {m.messageDetails}");
                    }
                }
                else
                {
                    Debug.Log($"[ClarNToon-Verify] OK: {sName} (warnings: {sWarn})");
                }
            }
            Debug.Log($"[ClarNToon-Verify] Summary: checked {shaderNames.Count} shaders, total errors = {errorCount}, total warnings = {warnCount}");
            return shaderNames.Count;
        }
    }
}
#endif
