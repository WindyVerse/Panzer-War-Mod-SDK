# Panzer War Mod SDK

**English** | [简体中文](README.zh-CN.md) | [Русский](README.ru.md)

Create your own vehicles, maps, sights, camouflage, decals and more for **Panzer War**. This Unity project includes the modding tools, runtime libraries and example assets you need to get started.

[Download the project](https://github.com/WindyVerse/Panzer-War-Mod-SDK/releases/latest) · [Modding documentation](https://doc.game.windyverse.net/)

## 1. Install Unity

Use **Unity 2022.3.62f1**, installed through Unity Hub. Use this exact version when opening the project.

To build Android mods, also install **Android Build Support**, including the Android SDK & NDK Tools and OpenJDK modules. You will need the game to test your finished mod.

## 2. Download and open the project

1. Open the [latest release](https://github.com/WindyVerse/Panzer-War-Mod-SDK/releases/latest).
2. Download **`Panzer-War-Mod-SDK-sdk-*.zip`** from Assets and extract the entire archive.
3. In Unity Hub, add the extracted **`UnityProject`** folder and open it with Unity 2022.3.62f1.
4. Let Unity finish downloading packages, importing assets and compiling scripts. The first import takes longer than later launches.

Keep `UnityProject` and `Packages` together in their original layout. The project references the neighboring `Packages` folder; copying only `UnityProject` will leave dependencies missing.

The release ZIP contains the actual DLLs and local dependencies, so **Git and Git LFS are not required** for this download. Choose the named project ZIP rather than GitHub's automatically generated **Source code (zip)**, which may contain LFS pointers instead of binary files.

## 3. Build your first mod

Start by building the included vehicle template before changing its assets. Paths beginning with `Assets/` below are relative to `UnityProject`.

1. Open **File → Build Settings**. For a Windows mod, select **PC, Mac & Linux Standalone**, choose Windows and the x86_64 architecture, then switch platform if necessary. For Android, select Android and switch platform.
2. In the Project window, select `Assets/ModManager/BuildPipline-Template-Vehicle.asset`.
3. In its Inspector, click **Build Linked Objects to AssetBundle** and wait for the resource build to finish.
4. Select `Assets/ModManager/Template-Blank-Vehicle.asset`, the mod package linked to that pipeline.
5. Click **Package Mod Now**. The editor opens the output folder when packaging finishes.
6. Install the generated `.modpack` in the game using the [mod installation guide](https://doc.game.windyverse.net/manual/gameplay/64310317e9947d97.html), then test it in the garage and in battle.

For the Windows vehicle example, the output is under:

```text
UnityProject/Build/Mod-Package/StandaloneWindows64/Template-Blank-Vehicle/
```

**Build separately for each target platform.** After changing assets or switching platforms, rebuild the linked objects before packaging again. A Windows mod package cannot be used as an Android package.

To try the map example, use `BuildPipline-Template-Blank.asset` and its linked package `Template-Blank-Scene.asset` in the same `Assets/ModManager` folder.

## 4. Create your own content

Use the [modding documentation](https://doc.game.windyverse.net/) for the full creation and publishing workflows. Start with the matching example:

| Content | Example assets |
| --- | --- |
| Vehicles | `Assets/Template-Vehicle` |
| Aircraft exterior, cockpit, damage, weapons and realistic flight | [Bf 109 F-2 configuration sample](UnityProject/Assets/Template-Bf109F2/README.md) |
| Maps | `Assets/Template-Scene` |
| Sights | `Assets/Template-UserSight` |
| Camouflage | `Assets/Template-Camo` |
| Decals | `Assets/Template-Decal` |
| Voice packs | `Assets/Template-VoicePack` |

Keep your own content in a separate folder under `Assets`. Create your own mod package and build pipeline using the examples as a reference, assign unique mod identifiers, and update the name, author, description and linked assets before sharing your mod. Keep those identifiers stable when releasing updates.

Set personal game paths and optional output-copy destinations in the editor's configuration tools. Personal settings are saved in `UnityProject/Assets/EditorStorage.json`; they do not need to be shared with other creators.

The bundled `Tutorials` folder contains older reference material. Some screenshots, download links and Unity versions there are outdated; use this README for installing this project and the documentation website for current guides.

## 5. Aircraft import tools and AI agents (MCP)

The **aircraft import tools** are in `Packages/Tools/com.windyverse.aircraftimport`: the editor actions are two editor DLLs that are not obfuscated (with `.pdb` files for debugging), and the generator `aircraft.py`, the damage recipe `damage.py` and the other scripts are in the package's `Tools~` folder, which Unity does not import. The scripts need Python 3; `damage.py` also needs Blender. The full workflow from model and spec file to validation, packing and test flight is in [Importing an aircraft from scratch](https://doc.game.windyverse.net/manual/en/mod/aircraft-import.html); the [Bf 109 F-2 sample](UnityProject/Assets/Template-Bf109F2/README.md) is a complete configuration of the kind it produces.

The editor starts its debug server when the project opens (**# MCP Agent Debug Server** in the GM window, port 19840 by default, or the next free one). `Packages/Sdk/com.shanghaiwindy.middlelayer/Tools~/mcp-unity-debug` is the MCP server that connects to it: the import tools' `editor_run`, inspecting and changing objects by path, screenshots, the console, test drives and flight debugging all go through it.

1. Install Node.js 18 or later and run `npm ci` in `Packages/Sdk/com.shanghaiwindy.middlelayer/Tools~/mcp-unity-debug`.
2. The `.mcp.json` file in the project root registers the server, with `UNITY_DEBUG_PROJECT` pointing at `UnityProject`. Clients that read `.mcp.json`, such as Claude Code, pick it up when started in the project root; configure other clients with the same command and environment variable.
3. Open `UnityProject` in Unity and wait for compilation before starting the client. The tool list is read from the running editor; `unity_reload_tools` reads it again.

Unity imports changes and compiles only when its window has focus. The `unity_focus` tool uses `Tools~/unity_focus.py` to bring Unity to the front and wait for the compile result; it supports Windows only.

## Get the project with Git instead

Install Git and Git LFS, then run:

```bash
git lfs install
git clone https://github.com/WindyVerse/Panzer-War-Mod-SDK.git
cd Panzer-War-Mod-SDK
git lfs pull
```

Then open `UnityProject` in Unity Hub. DLLs and other binary assets use **Git LFS**; the LFS download must finish before opening Unity.

## Troubleshooting

| Problem | What to check |
| --- | --- |
| Invalid DLL, missing plugin or a tiny text file where a DLL should be | For a Git checkout, run `git lfs pull`. For a ZIP download, use the named release ZIP, not Source code (zip). |
| Local packages cannot be found | Keep the full extracted directory and its original `UnityProject` / `Packages` layout. |
| Missing build cache when packaging | Build the pipeline's linked objects first, for the currently selected platform. |
| The game cannot load the mod | Check that the package targets your game's platform, then follow the installation guide above. |
| Errors on first opening the project | Confirm Unity 2022.3.62f1, let imports finish, then check the first relevant error in the Console. |

For an unresolved issue, include your SDK release version, Unity version, target platform and relevant Console error when [reporting it](https://github.com/WindyVerse/Panzer-War-Mod-SDK/issues).

## Updating the SDK

Back up your work first. Your mods and settings live in `UnityProject`; the SDK itself is the `Packages` folder.

1. Close Unity, delete the `Packages` folder of your SDK, and copy the `Packages` folder of the new release in its place. Do not extract the release over the old folder: files the new SDK removed would stay behind and can break compilation.
2. Keep your `UnityProject`. If a release changes files in `UnityProject` (compare them with the same files in the release ZIP), merge those changes into yours.
3. Git users: `git pull`, then `git lfs pull`.
4. Open `UnityProject`, let it finish importing, then rebuild and test your mods. Asset references and mod identifiers stay the same.

## License

See [LICENSE](LICENSE). Third-party plugins and assets retain their own licenses and notices.

