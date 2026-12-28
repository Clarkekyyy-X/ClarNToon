using System;
using System.IO;
using System.Diagnostics;
using System.Linq;
using UnityEditor;
using UnityEngine;
using UnityEngine.Rendering;
using Debug = UnityEngine.Debug;

// Copied only to the disposable project's Editor folder.
public static class ClarBenchmark
{
    public static void Run()
    {
        bool legacy = Environment.GetEnvironmentVariable("CLAR_STAGE") == "before";
        string brand = legacy ? "NaToon" : "ClarNToon";
        var shader = Shader.Find(brand);
        if (!shader || !shader.isSupported || SystemInfo.graphicsDeviceType != GraphicsDeviceType.Direct3D11)
            throw new Exception("Missing shader or D3D11 device");
        ShaderUtil.allowAsyncCompilation = false;
        Debug.Log($"CLAR device={SystemInfo.graphicsDeviceName} api={SystemInfo.graphicsDeviceType} color={QualitySettings.activeColorSpace} Unity={Application.unityVersion}");
        var collection = new ShaderVariantCollection();
        foreach (string keys in new[]{"DIRECTIONAL VERTEXLIGHT_ON", "DIRECTIONAL VERTEXLIGHT_ON SHADOWS_SCREEN"})
        {
            var variant = new ShaderVariantCollection.ShaderVariant(shader, PassType.ForwardBase, keys.Split(' '));
            if (!collection.Add(variant)) throw new Exception("Missing variant " + keys);
            var sw = Stopwatch.StartNew();
            collection.WarmUp();
            sw.Stop();
            if (!collection.isWarmedUp || ShaderUtil.ShaderHasError(shader)) throw new Exception("Variant failed " + keys);
            Debug.Log($"CLAR {brand} warmup {keys} {sw.Elapsed.TotalSeconds:F4}s");
            collection.Clear();
        }
        Draw(shader, legacy);
        Debug.Log("CLAR benchmark done");
    }

    public static float[] Draw(Shader shader, bool legacy)
    {
        string p = legacy ? "_Na" : "_Clar";
        QualitySettings.pixelLightCount = 1;
        RenderSettings.ambientMode = AmbientMode.Flat;
        RenderSettings.ambientLight = Color.black;
        RenderSettings.reflectionIntensity = 0;
        RenderSettings.skybox = null;
        var camera = new GameObject("Test view").AddComponent<Camera>();
        camera.renderingPath = RenderingPath.Forward;
        camera.transform.position = new Vector3(0,0,-2);
        camera.clearFlags = CameraClearFlags.SolidColor;
        camera.backgroundColor = Color.black;
        camera.allowHDR = true;
        camera.allowMSAA = false;
        var target = new RenderTexture(96,96,24,RenderTextureFormat.ARGBFloat,RenderTextureReadWrite.Linear);
        var image = new Texture2D(96,96,TextureFormat.RGBAFloat,false,true);
        var old = RenderTexture.active;
        camera.targetTexture = target;
        var mesh = GameObject.CreatePrimitive(PrimitiveType.Sphere);
        var mat = new Material(shader);
        mesh.GetComponent<Renderer>().sharedMaterial = mat;
        foreach(var key in new[]{"UseMultiLight","AddLightVertexPerPixel","UnifiedLighting","UsePorcelainSkin","UseRealtimeGI","UseGGXSpec","UseHairSpec","UseStockings","UseSSCS","BacklitRecovery"})
            if(mat.HasProperty(p+key)) mat.SetFloat(p+key,1);
        mat.SetFloat(p+"VertexLightFloor",0.7f);
        mat.SetFloat("_VertexLightStrength",0);
        mat.SetFloat("_LightMinLimit",0);
        mat.SetFloat("_AsUnlit",0);
        var sun = new GameObject("Sun").AddComponent<Light>();
        sun.type = LightType.Directional;
        sun.renderMode = LightRenderMode.ForcePixel;
        sun.intensity = .31f;
        sun.transform.rotation = Quaternion.Euler(20,25,0);
        var lights = Enumerable.Range(0,4).Select(i => {
            var l = new GameObject("Test light").AddComponent<Light>();
            l.type = LightType.Point;
            l.renderMode = LightRenderMode.ForceVertex;
            l.transform.position = new Vector3((i%2)*2-1,i/2*2-1,-.9f);
            l.color = new[]{Color.red,Color.green,Color.blue,Color.yellow}[i];
            l.range = 4;
            l.intensity = 1.2f;
            return l;
        }).ToArray();
        float[] results = new float[Environment.GetEnvironmentVariable("CLAR_STAGE") == "verify" ? 16 : 3];
        int forced = Shader.GetGlobalInteger("_UdonForceSceneLighting");
        float mirror = Shader.GetGlobalFloat("_VRChatMirrorMode");
        Texture2D probe=null;
        for(int i=0;i<results.Length;i++)
        {
            if(i==1) foreach(var l in lights) l.enabled=false;
            if(i==2) sun.enabled=false;
            if(i==3)
            {
                foreach(var key in new[]{"SkinMoisture","SkinTransmission","SkinVelvet","SkinNormalSmooth","AdaptivePenumbra","PenumbraProfile","SSCSStable","UseSSRim"})
                {
                    if(!mat.HasProperty(p+key)) throw new Exception("Missing " + key);
                    mat.SetFloat(p+key,1);
                }
            }
            if(i==4)
            {
                mat.SetFloat(p+"SSRimEnableLighting",0);
                Shader.SetGlobalFloat("_VRChatMirrorMode",1);
            }
            if(i==5)
            {
                Shader.SetGlobalFloat("_VRChatMirrorMode",0);
                Shader.SetGlobalInteger("_UdonForceSceneLighting",1);
                mat.SetFloat("_LightMinLimit",.4f);
                mat.SetFloat("_AsUnlit",.8f);
            }
            if(i==6)
            {
                Shader.SetGlobalInteger("_UdonForceSceneLighting",0);
                mat.SetFloat("_LightMinLimit",0);
                mat.SetFloat("_AsUnlit",0);
                foreach(var key in new[]{"UseMetalMatCap","UseFabricSheen","UseIBL","UseSkinRimSSS","UseHeightGrad",
                    "AdaptiveShadowFill","DayShadowRecovery","CastShadowRecv","SoftShadowMode","RampMode","UseLTCGI"})
                    mat.SetFloat(p+key,1);
            }
            if(i==7)
            {
                mat.SetFloat(p+"UseSSRim",0);
                foreach(var l in lights) l.enabled=true;
            }
            if(i==8) mat.SetFloat(p+"VertexLightFloor",0);
            if(i==9)
            {
                foreach(var l in lights) l.enabled=false;
                Shader.SetGlobalFloat("_UdonClarGI_Enabled",1);
                Shader.SetGlobalFloat("_UdonClarGI_ProbeBlend",1);
                Shader.SetGlobalVector("_UdonClarGI_ProbeCenter",Vector4.zero);
                foreach(var suffix in new[]{"SHAr","SHAg","SHAb"})
                    Shader.SetGlobalVector("_UdonClarGI_"+suffix,new Vector4(0,0,0,.12f));
            }
            if(i==10) Shader.SetGlobalFloat("_UdonClarGI_ProbeBlend",0);
            if(i==11)
            {
                probe=new Texture2D(4,1,TextureFormat.RGBAFloat,false,true);
                probe.SetPixels(new[]{new Color(.08f,.14f,.04f,1),Color.black,Color.black,Color.black});
                probe.Apply(false);
                Shader.SetGlobalTexture("_UdonClarGI_SH_Tex",probe);
                Shader.SetGlobalFloat("_UdonClarGI_UseTex",1);
                Shader.SetGlobalFloat("_UdonClarGI_ProbeBlend",1);
            }
            if(i==12)
            {
                probe.SetPixel(0,0,Color.black);
                probe.Apply(false);
            }
            if(i==13)
            {
                Shader.SetGlobalFloat("_UdonClarGI_Enabled",0);
                Shader.SetGlobalFloat("_UdonClarGI_UseTex",0);
                Shader.SetGlobalFloat("_UdonClarGI_ProbeBlend",0);
                Shader.SetGlobalTexture("_UdonClarGI_SH_Tex",null);
                foreach(var suffix in new[]{"SHAr","SHAg","SHAb"})
                    Shader.SetGlobalVector("_UdonClarGI_"+suffix,Vector4.zero);
                UnityEngine.Object.DestroyImmediate(probe);
                camera.orthographic=true;
                camera.orthographicSize=.7f;
                camera.depthTextureMode=DepthTextureMode.Depth;
                sun.enabled=true;
                mat.SetFloat(p+"UseSSRim",1);
                mat.SetFloat(p+"SSRimEnableLighting",1);
            }
            if(i==14) Shader.SetGlobalFloat("_VRChatMirrorMode",1);
            if(i==15)
            {
                Shader.SetGlobalFloat("_VRChatMirrorMode",0);
                camera.orthographic=false;
                QualitySettings.pixelLightCount=5;
                mat.SetFloat("_BlendOpFA",(float)BlendOp.Add);
                mat.SetFloat("_SrcBlendFA",(float)BlendMode.One);
                mat.SetFloat("_DstBlendFA",(float)BlendMode.One);
                foreach(var l in lights) { l.renderMode=LightRenderMode.ForcePixel; l.enabled=true; }
            }
            var sw = Stopwatch.StartNew();
            camera.Render();
            RenderTexture.active = target;
            image.ReadPixels(new Rect(0,0,96,96),0,0);
            image.Apply(false);
            sw.Stop();
            var rgb = image.GetPixels().SelectMany(c=>new[]{c.r,c.g,c.b}).ToArray();
            if(rgb.Any(v=>float.IsNaN(v)||float.IsInfinity(v))) throw new Exception("Non-finite render");
            results[i]=rgb.Max(v=>Math.Abs(v));
            File.WriteAllBytes("frame-"+shader.name+"-"+i+".bin",image.GetRawTextureData());
            Debug.Log($"CLAR {shader.name} render {i} {sw.Elapsed.TotalSeconds:F4}s peak={results[i]:R} mean={rgb.Average():R}");
        }
        Shader.SetGlobalInteger("_UdonForceSceneLighting",forced);
        Shader.SetGlobalFloat("_VRChatMirrorMode",mirror);
        foreach(var l in lights.Append(sun)) UnityEngine.Object.DestroyImmediate(l.gameObject);
        camera.targetTexture=null;
        RenderTexture.active=old;
        foreach(var o in new UnityEngine.Object[]{mesh, mat, camera.gameObject, image, target})
            UnityEngine.Object.DestroyImmediate(o);
        if(ShaderUtil.ShaderHasError(shader)) throw new Exception("Render shader errors");
        return results;
    }
}
