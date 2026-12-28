// Standalone import smoke test. The disposable project contains only lilToon and this script.
using System;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEngine;

public static class ClarInstall
{
    private const string PackageRoot = "Assets/ClarNToon";

    public static void Check()
    {
        if (!Application.isBatchMode || !File.Exists(".clar-verify") ||
            !Directory.Exists(PackageRoot) || Directory.Exists("Assets/NaToon"))
            throw new InvalidOperationException("A clean isolated project is required");
        var assemblies = AppDomain.CurrentDomain.GetAssemblies().Select(a=>a.GetName().Name).ToArray();
        if (!assemblies.Contains("ClarNToon.Editor") || !assemblies.Contains("ClarNToon.WorldGI") ||
            assemblies.Contains("NaToon.Editor") || !Shader.Find("lilToon") || !Shader.Find("ClarNToon"))
            throw new InvalidOperationException("Standalone package load failed");
        var files=Directory.GetFiles(PackageRoot, "*", SearchOption.AllDirectories)
            .Where(p=>p.EndsWith(".lilcontainer") || p.EndsWith(".shader")).ToArray();
        if (files.Length!=16) throw new InvalidOperationException("Missing shader assets");
        foreach (var file in files)
        {
            var shader=AssetDatabase.LoadAssetAtPath<Shader>(file.Replace('\\','/'));
            if (!shader || !shader.isSupported || ShaderUtil.GetShaderMessages(shader).Any(m=>
                m.severity==UnityEditor.Rendering.ShaderCompilerMessageSeverity.Error ||
                m.severity==UnityEditor.Rendering.ShaderCompilerMessageSeverity.Warning))
                throw new InvalidOperationException("Shader import failed " + file);
        }
        Debug.Log("CLAR install done, 2 assemblies and 16 shaders, legacy package absent");
    }
}
