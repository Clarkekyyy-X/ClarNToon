// Run only in the disposable test project. All inputs are generated primitives or new materials.
using System;
using System.IO;
using System.Collections.Generic;
using System.Linq;
using lilToon;
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;
using Object = UnityEngine.Object;
using Styles = lilToon.ClarNToonStylePresets;
using Tool = lilToon.ClarNToonAvatarTool;
using Role = lilToon.ClarNToonMaterialRole;
using Style = lilToon.ClarNToonStylePresetId;
using Mood = lilToon.ClarNToonLightingAtmosphereId;

public static class ClarVerify
{
    private const string Root = "Assets/ClarNToon";
    private static int passed;
    private static readonly string[] Advanced = {
        "UsePorcelainSkin", "SkinMoisture", "SkinTransmission", "SkinVelvet", "SkinNormalSmooth",
        "AdaptivePenumbra", "PenumbraProfile", "SSCSStable", "UnifiedLighting", "VertexLightFloor", "BacklitRecovery"
    };
    private static readonly string[] Modes = {
        "", "Cutout", "CutoutOutline", "OpaqueOutline", "OnePassTransparent", "OnePassTransparentOutline",
        "Transparent", "TransparentOutline", "TwoPassTransparent", "TwoPassTransparentOutline"
    };
    private static readonly string[] ResetFields = Advanced.Concat(new[]{
        "AdaptiveShadowFill","DayShadowRecovery","SoftShadowMode","CastShadowRecv","CastShadowFaceWarmth",
        "UseSSCS","UseSSRim","UseHairShadow","UseRealtimeGI","UseLTCGI","RampMode","UseHeightGrad",
        "UseSkinRimSSS","UseColoredOutline","UseHairSpec","UseGGXSpec","UseIBL","UseFabricSheen",
        "UseStockings","UseMetalMatCap","UseGTTonemap","UseMultiLight","WorldLightMatch","DarkShadowLift","BakedProbeBounce"
    }).ToArray();

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException("CLAR failed " + message);
        passed++;
    }

    private static string Named(string brand, string mode) => mode == "" ? brand : "Hidden/" + brand + "/" + mode;
    private static bool Near(float a, float b) => Mathf.Abs(a-b) <= 0.000001f;

    public static void Run()
    {
        if (!Application.isBatchMode || !File.Exists(".clar-verify")) throw new Exception("Isolated batch project required");
        ShaderUtil.allowAsyncCompilation = false;
        if (Application.unityVersion != "2022.3.22f1" || SystemInfo.graphicsDeviceType != GraphicsDeviceType.Direct3D11)
            throw new Exception("Unexpected test configuration");
        var assemblies = AppDomain.CurrentDomain.GetAssemblies();
        foreach (string name in new[]{"ClarNToon.Editor", "ClarNToon.WorldGI", "NaToon.Editor", "NaToon.WorldGI"})
            if (!assemblies.Any(a=>a.GetName().Name==name)) throw new Exception("Missing assembly " + name);
        Debug.Log("CLAR assembly coexistence OK");
        var expected = new HashSet<string>(Modes.Select(s=>Named("ClarNToon",s)));
        foreach (string mode in new[]{"opaque","cutout","transparent"}) expected.Add("Hidden/cntpass_"+mode);
        string[] containers = Directory.GetFiles(Root+"/Shader","*.lilcontainer");
        if (containers.Length != 13) throw new Exception("Container inventory");
        var shaders = containers.Select(path=>AssetDatabase.LoadAssetAtPath<Shader>(path.Replace('\\','/'))).ToArray();
        if (shaders.Any(s=>!s || !s.isSupported) || !expected.SetEquals(shaders.Select(s=>s.name)))
            throw new Exception("Container load or support");
        var world = Directory.GetFiles(Root+"/WorldGI/Shaders","*.shader")
            .Select(p=>AssetDatabase.LoadAssetAtPath<Shader>(p.Replace('\\','/'))).ToArray();
        if (world.Length!=3 || world.Any(s=>!s || !s.isSupported)) throw new Exception("World shaders");
        Migration();
        StockModes();
        MaterialSwaps();
        ProbeAssets();
        Presets();
        Health();
        Debug.Log($"CLAR editor assertions={passed}");
        var result = ClarBenchmark.Draw(Shader.Find("ClarNToon"), false);
        Check(result[0] > result[1] && result[1] > 0 && result[0] < 1f, "Four lights, directional only");
        Check(result[2]==0f,"Nonzero dark frame");
        Check(result[3]==0f,"Nonzero advanced dark frame");
        Check(result[4]==0f,"Nonzero mirror rim with lighting influence at zero");
        Check(result[5]==0f,"World force-scene lighting did not override the material");
        Check(result[6]==0f,"Nonzero full material stack in black room");
        Check(result[7]>0f && result[7]<1f,"Four point lights without a key");
        Check(result[8]==0f,"Zero vertex gain and floor");
        Check(result[9]>0f && result[9]<1f,"ClarGI uniform bands");
        Check(result[10]==0f,"Zero live probe weight");
        Check(result[11]>0f && result[11]<1f,"ClarGI texture bands");
        Check(result[12]==0f,"Black ClarGI texture");
        Check(result[13]>0f && result[13]<1f,"Orthographic depth");
        Check(result[14]>0f && result[14]<1f,"Mirror with depth texture");
        Check(result[15]>0f && result[15]<4f,"ForwardAdd per-pixel lights");
        CompareFrames();
        Debug.Log($"CLAR render and editor assertions={passed}");

        int compiled=0, passCount=0;
        foreach (var sh in shaders.Concat(world))
        {
            var mat = new Material(sh);
            if (mat.passCount == 0 || (shaders.Contains(sh) &&
                (mat.FindPass("FORWARD")<0 || mat.FindPass("CLARNTOON_HAIR_SHADOW")<0)))
                throw new Exception("Missing pass "+sh.name);
            for (int index=0; index<mat.passCount; ++index)
            {
                ShaderUtil.CompilePass(mat,index,true);
                if (!ShaderUtil.IsPassCompiled(mat,index))
                    throw new Exception("Pass failed "+sh.name+" "+mat.GetPassName(index));
                passCount++;
            }
            Debug.Log($"CLAR compiled {sh.name} passes={mat.passCount}");
            Object.DestroyImmediate(mat);
            compiled++;
        }
        int warnings=0,errors=0;
        foreach(var sh in shaders.Concat(world))
        {
            if (!sh.isSupported) throw new Exception("Unsupported " + sh.name);
            foreach(var msg in ShaderUtil.GetShaderMessages(sh))
            {
                if(msg.severity==UnityEditor.Rendering.ShaderCompilerMessageSeverity.Error) errors++;
                if(msg.severity==UnityEditor.Rendering.ShaderCompilerMessageSeverity.Warning) warnings++;
                Debug.Log($"CLAR {sh.name} {msg.severity} {msg.message}");
            }
        }
        Debug.Log($"CLAR containers=13 world=3 compiled={compiled} supported=16 passes={passCount} errors={errors} warnings={warnings}");
        if (warnings+errors!=0) throw new Exception("Shader diagnostics");
        AssetDatabase.SaveAssets();
        string dest=Environment.GetEnvironmentVariable("CLAR_EXPORT");
        AssetDatabase.ExportPackage("Assets/ClarNToon",dest,ExportPackageOptions.Recurse);
        if(!File.Exists(dest) || new FileInfo(dest).Length==0) throw new Exception("Export failed");
        Debug.Log("CLAR verify done");
    }

    private static void Migration()
    {
        const string Src = "Assets/Synthetic";
        AssetDatabase.CreateFolder("Assets","Synthetic");
        var go = new GameObject("Fixture");
        var renderer = go.AddComponent<MeshRenderer>();
        var tex = new Texture2D(2,2);
        AssetDatabase.CreateAsset(tex, Src+"/Texture.asset");
        var stock = new Material(Shader.Find("lilToon")) { renderQueue=2147 };
        stock.SetTexture("_MainTex",tex);
        stock.SetTextureOffset("_MainTex", new Vector2(.25f,.5f));
        stock.SetFloat("_LightMinLimit",.037f);
        stock.SetFloat("_BlendOpFA",2);
        stock.SetColor("_Color",new Color(.2f,.3f,.4f,.6f));
        AssetDatabase.CreateAsset(stock,Src+"/Stock.mat");
        var originals = new List<Material>{stock};
        var values = new Dictionary<string,string>();
        int expected=0;
        foreach (var mode in Modes)
        {
            Shader old=Shader.Find(Named("NaToon",mode));
            Check(old && Tool.MapToClarNToonShader(old)==Shader.Find(Named("ClarNToon",mode)),"mode "+mode);
            var m = new Material(old){renderQueue=2400+originals.Count};
            m.SetOverrideTag("NaToonRole","Hair");
            m.SetOverrideTag("NaToonSourceGuid",AssetDatabase.AssetPathToGUID(Src+"/Stock.mat"));
            m.SetOverrideTag("NaToonSourceName","Stock");
            m.SetOverrideTag("FixtureTag","Keep");
            for (int i=0;i<old.GetPropertyCount();i++)
            {
                var key=old.GetPropertyName(i);
                if(!key.StartsWith("_Na",StringComparison.Ordinal)) continue;
                expected++;
                switch(old.GetPropertyType(i))
                {
                    case ShaderPropertyType.Texture:
                        m.SetTexture(key,tex);
                        m.SetTextureScale(key,new Vector2(2,3));
                        m.SetTextureOffset(key,new Vector2(.4f,.2f));
                        break;
                    case ShaderPropertyType.Color: m.SetColor(key,new Color(1.23f,.34f,.56f,.78f));break;
                    case ShaderPropertyType.Vector: m.SetVector(key,new Vector4(-.11f,.23f,-.34f,.48f));break;
                    case ShaderPropertyType.Int: m.SetInteger(key,1); break;
                    default: m.SetFloat(key,(i%53+1)/55f);break;
                }
            }
            AssetDatabase.CreateAsset(m,Src+"/Source"+originals.Count+".mat");
            originals.Add(m);
        }
        AssetDatabase.SaveAssets();
        foreach(var m in originals) values[AssetDatabase.GetAssetPath(m)] = File.ReadAllText(AssetDatabase.GetAssetPath(m));
        var source=originals.Concat(new[]{stock,originals[1]}).ToArray();
        renderer.sharedMaterials=source;
        string folder=Tool.BuildAvatarMaterialFolder(go);
        Check(folder=="Assets/ClarNToon_Materials/Fixture","clone folder");
        Undo.IncrementCurrentGroup();
        int group=Undo.GetCurrentGroup();
        var report=Tool.ConvertAvatarHierarchyToClarNToonWithReport(go,folder,true,true);
        AssetDatabase.SaveAssets();
        Undo.FlushUndoRecordObjects();
        Undo.CollapseUndoOperations(group);
        var clones=renderer.sharedMaterials;
        Check(report.ConvertedMaterialCount==11 && report.MigratedMaterialCount==10,"unique material count");
        Check(expected==1830 && report.MigratedPropertyCount==expected,"typed property count "+expected);
        Check(clones[11]==clones[0] && clones[12]==clones[1],"shared slots");
        foreach (var clone in clones.Distinct())
        {
            string path=AssetDatabase.GetAssetPath(clone);
            AssetDatabase.ImportAsset(path, ImportAssetOptions.ForceUpdate | ImportAssetOptions.ForceSynchronousImport);
            Check(AssetDatabase.LoadAssetAtPath<Material>(path)==clone, "persistent clone");
        }
        Check(clones[0].shader.name=="ClarNToon" && clones[0].GetTexture("_MainTex")==tex &&
            clones[0].GetTextureOffset("_MainTex")==stock.GetTextureOffset("_MainTex") &&
            clones[0].GetColor("_Color")==stock.GetColor("_Color") && clones[0].GetFloat("_BlendOpFA")==2 &&
            Near(clones[0].GetFloat("_LightMinLimit"),.037f),"lilToon values");
        for(int n=0;n<originals.Count;n++)
        {
            var a=originals[n];var b=clones[n];
            Check(a!=b && a.renderQueue==b.renderQueue && AssetDatabase.GetAssetPath(b).StartsWith(folder+"/"),"clone isolation");
            if(n==0)continue;
            Check(Styles.DetectRole(b)==Role.Hair && b.shader.name==Named("ClarNToon",Modes[n-1]),"role and mode");
            Check(b.GetTag("NaToonRole",false,"")=="" && b.GetTag("NaToonSourceGuid",false,"")=="" &&
                b.GetTag("NaToonSourceName",false,"")=="" && b.GetTag("FixtureTag",false,"")=="Keep",
                "no stale ownership or lost custom tag");
            for(int i=0;i<a.shader.GetPropertyCount();i++)
            {
                string k=a.shader.GetPropertyName(i);
                if (!k.StartsWith("_Na",StringComparison.Ordinal))continue;
                string d="_Clar"+k.Substring(3);
                bool equal;
                switch(a.shader.GetPropertyType(i))
                {
                    case ShaderPropertyType.Texture: equal=a.GetTexture(k)==b.GetTexture(d) &&
                        a.GetTextureScale(k).Equals(b.GetTextureScale(d)) && a.GetTextureOffset(k).Equals(b.GetTextureOffset(d));break;
                    case ShaderPropertyType.Color: equal=a.GetColor(k).Equals(b.GetColor(d));break;
                    case ShaderPropertyType.Vector: equal=a.GetVector(k).Equals(b.GetVector(d));break;
                    case ShaderPropertyType.Int: equal=a.GetInteger(k)==b.GetInteger(d);break;
                    default: equal=a.GetFloat(k)==b.GetFloat(d);break;
                }
                if (!equal && a.shader.GetPropertyType(i)==ShaderPropertyType.Color)
                    Debug.Log($"CLAR color {d} {a.GetColor(k).ToString("F9")} vs {b.GetColor(d).ToString("F9")}");
                Check(b.HasProperty(d) && equal, "migration "+d);
            }
        }
        Undo.PerformUndo();
        Check(renderer.sharedMaterials.SequenceEqual(source),"assignment undo");
        Undo.PerformRedo();
        Check(renderer.sharedMaterials.SequenceEqual(clones),"assignment redo");
        Check(Tool.ConvertAvatarHierarchyToClarNToonWithReport(go,folder,true,true).ConvertedMaterialCount==0,"repeat");
        Check(Tool.RestoreOriginalMaterials(go)==source.Length && renderer.sharedMaterials.SequenceEqual(source),"restore");
        Undo.FlushUndoRecordObjects();
        Undo.PerformUndo();
        Check(renderer.sharedMaterials.SequenceEqual(clones),"restore undo");
        AssetDatabase.SaveAssets();
        foreach(var pair in values)Check(File.ReadAllText(pair.Key)==pair.Value,"source unchanged");
        Object.DestroyImmediate(go);
        Debug.Log($"CLAR migration properties={expected} assertions={passed}");
    }

    private static void StockModes()
    {
        var go = new GameObject("StockModes");
        var renderer = go.AddComponent<MeshRenderer>();
        var source = new Material[Modes.Length];
        for(int i=0;i<Modes.Length;i++)
        {
            string name = i==0 ? "lilToon" : "Hidden/lilToon" + (Modes[i]=="OpaqueOutline" ? "Outline" : Modes[i]);
            var shader = Shader.Find(name);
            Check(shader && shader.isSupported && Tool.MapToClarNToonShader(shader)==Shader.Find(Named("ClarNToon",Modes[i])),name);
            var m = new Material(shader){renderQueue=2500+i};
            m.SetColor("_Color",new Color(.23f,.34f,.56f,.78f));
            m.SetFloat("_AsUnlit",.17f);
            m.SetFloat("_VertexLightStrength",.24f);
            m.SetFloat("_BlendOpFA",2);
            AssetDatabase.CreateAsset(m,"Assets/Synthetic/StockMode"+i+".mat");
            source[i]=m;
        }
        renderer.sharedMaterials=source;
        var report=Tool.ConvertAvatarHierarchyToClarNToonWithReport(go,Tool.BuildAvatarMaterialFolder(go),true,true);
        Check(report.ConvertedMaterialCount==Modes.Length && report.MigratedMaterialCount==0,"stock modes");
        var clones=renderer.sharedMaterials;
        for(int i=0;i<Modes.Length;i++)
        {
            var m=clones[i];
            Check(m!=source[i] && m.shader.name==Named("ClarNToon",Modes[i]) && m.renderQueue==2500+i,"stock mode "+i);
            Check(m.GetColor("_Color").Equals(source[i].GetColor("_Color")) && m.GetFloat("_AsUnlit")==.17f &&
                  m.GetFloat("_VertexLightStrength")==.24f && m.GetFloat("_BlendOpFA")==2,"unchanged stock values "+i);
            Check(ResetFields.All(k=>m.HasProperty("_Clar"+k) && m.GetFloat("_Clar"+k)==0),"stock reset "+i);
        }
        Check(Tool.RestoreOriginalMaterials(go)==Modes.Length && renderer.sharedMaterials.SequenceEqual(source),"stock restore");
        Check(Tool.SanitizeAssetName("..")=="Avatar","folder traversal");
        Check(Tool.MapToClarNToonShader(Shader.Find("Standard"))==Shader.Find("Standard"),"unrelated shader");
        Object.DestroyImmediate(go);
        Debug.Log($"CLAR stock modes={Modes.Length} reset fields={ResetFields.Length}");
    }

    private static void Presets()
    {
        var shader=Shader.Find("ClarNToon");
        var materials=new List<Material>();
        foreach(Role role in Enum.GetValues(typeof(Role)))
        {
            var m=new Material(shader);
            materials.Add(m);
            Check(Advanced.All(k=>m.HasProperty("_Clar"+k) && m.GetFloat("_Clar"+k)==0),"defaults");
            Styles.SetRoleOverride(m,role,false);
            Check(Styles.DetectRole(m)==role,"role "+role);
            int profile=role==Role.Hair?2:(role==Role.Face||role==Role.Skin?1:0);
            foreach(Style style in Enum.GetValues(typeof(Style)))
            {
                Styles.ApplyStylePreset(m,style,role,recordUndo:false);
                Check(m.GetFloat("_ClarUsePorcelainSkin")== (profile==1?1:0) &&
                      m.GetFloat("_ClarPenumbraProfile")==profile, "profile "+role+" "+style);
                if(role==Role.Skin)Check(Near(m.GetFloat("_ClarSkinMoisture"),new[]{.62f,.68f,.56f,.46f}[(int)style]),"style "+style);
            }
            foreach(Mood mood in Enum.GetValues(typeof(Mood)))
            {
                float before=m.GetFloat("_ClarWorldLightMatch");
                Styles.ApplyLightingAtmosphere(m,mood,false);
                float w=new[]{.58f,.78f,.92f,1f}[(int)mood];
                float d=new[]{.60f,.38f,-.35f,-1f}[(int)mood];
                float b=new[]{.85f,.80f,.55f,.25f}[(int)mood];
                Check(role==Role.Effect?m.GetFloat("_ClarWorldLightMatch")==before:
                    Near(m.GetFloat("_ClarWorldLightMatch"),w) && Near(m.GetFloat("_ClarDarkShadowLift"),d) &&
                    Near(m.GetFloat("_ClarBakedProbeBounce"),b) && (mood!=Mood.PitchDark || m.GetFloat("_ClarBacklitRecovery")==0),"atmosphere "+mood);
            }
            foreach(string key in ResetFields)m.SetFloat("_Clar"+key,.75f);
        }
        Check(materials.Count==7,"role count");
        Undo.IncrementCurrentGroup();
        int g=Undo.GetCurrentGroup();
        foreach(var m in materials)Styles.DisableAllClarNToonFeatures(m);
        Undo.FlushUndoRecordObjects();
        Undo.CollapseUndoOperations(g);
        bool All(float value)=>materials.All(m=>ResetFields.All(k=>m.HasProperty("_Clar"+k) && m.GetFloat("_Clar"+k)==value));
        foreach(var m in materials)
            foreach(var k in ResetFields)
                Check(m.HasProperty("_Clar"+k) && m.GetFloat("_Clar"+k)==0,"reset "+k);
        Undo.PerformUndo();
        Check(All(.75f),"multi-material undo");
        Undo.PerformRedo();
        Check(All(0),"multi-material redo");
        foreach(var m in materials)Object.DestroyImmediate(m);
    }

    private static void MaterialSwaps()
    {
        const string path="Assets/Synthetic/";
        var root=new GameObject("SwapFixture");
        var renderer=root.AddComponent<MeshRenderer>();
        var animator=root.AddComponent<Animator>();
        var source=new Material(Shader.Find("lilToon"));
        var alternate=new Material(Shader.Find("NaToon"));
        alternate.SetFloat("_NaSkinVelvet",.37f);
        AssetDatabase.CreateAsset(source,path+"Base.mat");
        AssetDatabase.CreateAsset(alternate,path+"Alternate.mat");
        renderer.sharedMaterial=source;
        var clip=new AnimationClip();
        var binding=EditorCurveBinding.PPtrCurve("",typeof(MeshRenderer),"m_Materials.Array.data[0]");
        AnimationUtility.SetObjectReferenceCurve(clip,binding,new[]{
            new ObjectReferenceKeyframe{time=0,value=source},
            new ObjectReferenceKeyframe{time=1,value=alternate}});
        AssetDatabase.CreateAsset(clip,path+"Swap.anim");
        var ctrl=UnityEditor.Animations.AnimatorController.CreateAnimatorControllerAtPathWithClip(path+"Swap.controller",clip);
        animator.runtimeAnimatorController=ctrl;
        string folder=Tool.BuildAvatarMaterialFolder(root);
        Tool.EnsureAssetFolder(folder);
        string tag=AssetDatabase.AssetPathToGUID(path+"Base.mat").Substring(0,8);
        var unrelated=new Material(Shader.Find("ClarNToon"));
        AssetDatabase.CreateAsset(unrelated,folder+"/Base_"+tag+"_ClarNToon.mat");
        AssetDatabase.SaveAssets();
        var snapshot=new[]{source,alternate,unrelated,(Object)clip,ctrl}
            .ToDictionary(o=>AssetDatabase.GetAssetPath(o),o=>File.ReadAllBytes(AssetDatabase.GetAssetPath(o)));
        Undo.IncrementCurrentGroup();
        int group=Undo.GetCurrentGroup();
        var report=Tool.ConvertAvatarHierarchyToClarNToonWithReport(root,folder,true,true,autoRemapAnimations:true);
        Undo.FlushUndoRecordObjects();
        Undo.CollapseUndoOperations(group);
        var replacement=animator.runtimeAnimatorController;
        Check(report.RemappedAnimationClipCount==1 && report.RemappedControllerCount==1 &&
              report.RemainingSwapClipCount==0 && replacement!=ctrl,"controller remap");
        Check(renderer.sharedMaterial!=unrelated && renderer.sharedMaterial!=source,"short filename collision");
        var keys=AnimationUtility.GetObjectReferenceCurve(replacement.animationClips.Single(),binding);
        Check(keys.Length==2 && keys[0].value==renderer.sharedMaterial,"base key");
        Check(keys[1].value is Material switched && switched!=alternate && switched.shader.name=="ClarNToon" &&
            switched.GetFloat("_ClarSkinVelvet")==.37f && keys[1].time==1,"animation-only legacy material");
        Undo.PerformUndo();
        Check(animator.runtimeAnimatorController==ctrl && renderer.sharedMaterial==source,"controller and slot undo");
        Undo.PerformRedo();
        Check(animator.runtimeAnimatorController==replacement && renderer.sharedMaterial==keys[0].value,"controller and slot redo");
        AssetDatabase.SaveAssets();
        foreach(var pair in snapshot)
            Check(File.ReadAllBytes(pair.Key).SequenceEqual(pair.Value),"protected swap source "+pair.Key);
        Object.DestroyImmediate(root);
    }

    private static void ProbeAssets()
    {
        var src=new Texture3D(2,2,2,TextureFormat.RGBAFloat,false);
        foreach(float bad in new[]{-.5f,float.NaN,float.PositiveInfinity})
        {
            src.SetPixels(Enumerable.Repeat(new Color(.2f,bad,.4f,1),8).ToArray());
            src.Apply(false);
            Check(!ClarGIBakeryVolumeHelper.PurifySingleBandBakeryL0Texture3D(src,out string error) &&
                  !string.IsNullOrEmpty(error),"invalid probe voxel");
        }
        src.SetPixels(Enumerable.Repeat(new Color(.2f,.3f,.4f,1),8).ToArray());
        src.Apply(false);
        var copy=ClarGIBakeryVolumeHelper.PurifySingleBandBakeryL0Texture3D(src,out string message);
        Check(copy && copy!=src && message=="" && src.GetPixels()[0].g==.3f,"probe clone");
        Object.DestroyImmediate(copy);
        Object.DestroyImmediate(src);
    }

    private static void Health()
    {
        var m=new Material(Shader.Find("ClarNToon"));
        Styles.SetRoleOverride(m,Role.Hair,false);
        Styles.ApplyMultiLightBlendMode(m,true,false);
        foreach(var k in new[]{"_ClarUsePorcelainSkin","_ClarAddLightVertexPerPixel","_ClarAdaptivePenumbra"})m.SetFloat(k,1);
        foreach(var k in new[]{"_ClarVertexLightFloor","_VertexLightStrength","_ClarPenumbraProfile","_ClarAdaptiveShadowFill"})m.SetFloat(k,0);
        m.SetFloat("_LightMinLimit",.3f);
        var empty=new List<Material>();
        ClarNToonAvatarHealthCheckReport Scan()=>ClarNToonAvatarHealthCheck.RunAvatarHealthCheck(null,new List<Material>{m},empty,empty);
        var report=Scan();
        Check(report.SilentVertexLightMats.Contains(m),"silent lights");
        Check(report.NonSkinPorcelainMats.Contains(m),"non-skin");
        Check(report.PenumbraMismatchMats.Contains(m),"hair penumbra");
        Check(report.DarkGlowRiskMats.Contains(m),"darkness risk");
        ClarNToonAvatarHealthCheck.ApplyAllAutoFixes(null,report,empty);
        Check(Near(m.GetFloat("_ClarVertexLightFloor"),.7f) && m.GetFloat("_VertexLightStrength")==0,"floor fix");
        Check(m.GetFloat("_ClarUsePorcelainSkin")==0,"skin fix");
        Check(m.GetFloat("_ClarPenumbraProfile")==2,"penumbra fix");
        Check(m.GetFloat("_ClarAdaptiveShadowFill")==1,"dark fix");
        var again=Scan();
        Check(again.SilentVertexLightMats.Count+again.NonSkinPorcelainMats.Count+
              again.PenumbraMismatchMats.Count+again.DarkGlowRiskMats.Count==0,"health recheck");
        Object.DestroyImmediate(m);
    }

    private static void CompareFrames()
    {
        for (int i=0;i<2;i++)
        {
            float[] Read(string brand)
            {
                var bytes=File.ReadAllBytes($"frame-{brand}-{i}.bin");
                var pixels=new float[bytes.Length/sizeof(float)];
                Buffer.BlockCopy(bytes,0,pixels,0,bytes.Length);
                return pixels;
            }
            var a=Read("NaToon"); var b=Read("ClarNToon");
            float delta=a.Zip(b,(x,y)=>Math.Abs(x-y)).Max();
            Debug.Log($"CLAR render comparison frame {i} maxDelta={delta:R}");
            Check(a.Length==b.Length && delta<.0001f,"render regression "+i);
        }
    }
}
