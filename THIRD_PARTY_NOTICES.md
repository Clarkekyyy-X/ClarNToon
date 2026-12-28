# ClarNToon third-party notices

[The Unlicense](https://spdx.org/licenses/Unlicense.html) covers the original ClarNToon contributions. Third-party files keep their own terms. The paths below are relative to the installed package, `Assets/ClarNToon`.

## Software

- [lilToon](https://github.com/lilxyzw/lilToon) by lilxyzw, MIT. ClarNToon uses the custom shader importer, pass templates and Editor API. Install this dependency separately. Keep the upstream copyright and MIT permission notice if redistributing lilToon.
- [VRC Light Volumes](https://github.com/REDSIM/VRCLightVolumes) by RED_SIM, copyright 2025, MIT. The two embedded headers are in `Shader/VRC Light Volumes/`. Redistribute their copyright and permission notice in `Shader/VRC Light Volumes/LICENSE.md`.
- [LTCGI](https://github.com/PiMaker/ltcgi) by `_pi_/pimaker`, copyright 2022, MIT. The embedded avatar includes in `Shader/LTCGI/` incorporate portions of [the LTC reference implementation](https://github.com/selfshadow/ltc_code) under the BSD-3 terms with a paper citation in the bundled notice. Keep the complete `Shader/LTCGI/LICENSE.md` with both notices. Preserve the BSD copyright, conditions and disclaimer in source distributions and reproduce them in the documentation or other materials provided with binary distributions. Include the paper reference below when using or adapting this code. The separate promotional images listed at the end of that license are not bundled.

## Lineage

Thanks to the NaToon contributors for the original shader integration, material tools and WorldGI code. The migration reader recognizes the source shader and its property names to copy existing materials. The separate predecessor package is optional and is not redistributed here.

## Rendering references

- Eric Heitz, Jonathan Dupuy, Stephen Hill and David Neubelt. *Real-Time Polygonal-Light Shading with Linearly Transformed Cosines*, ACM Transactions on Graphics (Proceedings of ACM SIGGRAPH 2016) 35(4), 2016. [Project page](https://eheitzresearch.wordpress.com/415-2/).
- James T. Kajiya and Timothy L. Kay. *Rendering Fur with Three Dimensional Textures*, SIGGRAPH 1989. Anisotropic hair highlights.
- Alejandro Conty Estevez and Christopher Kulla. *Production Friendly Microfacet Sheen BRDF*, SIGGRAPH 2017. Fabric sheen.
- Pascal Barla, Joëlle Thollot and Lee Markosian. *X-Toon: An Extended Toon Shader*, NPAR 2006. Stylized shading.
- Randima Fernando. *Percentage-Closer Soft Shadows*, 2005. Shadow filtering from existing scene shadow maps.
- Colin Barré-Brisebois and Marc Bouchard. *Approximating Translucency for a Fast, Cheap and Convincing Subsurface Scattering Look*, GDC 2011. Transmitted light.
- Jorge Jimenez. *Next Generation Post Processing in Call of Duty: Advanced Warfare*, SIGGRAPH 2014. Interleaved gradient noise.
- Hajime Uchimura. *HDR Theory and Practice*, CEDEC 2017. Tone mapping.

## lilToon MIT notice

```text
MIT License

Copyright (c) 2020-present lilxyzw

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
