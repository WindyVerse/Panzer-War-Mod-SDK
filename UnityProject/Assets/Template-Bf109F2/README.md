# Bf 109 F-2 · 飞机配置示例 / Aircraft configuration sample

从 [Sample-Bf109F2_FlightData.asset](Sample-Bf109F2_FlightData.asset) 开始。示例使用街机飞行配置，机体和第一人称座舱各有一份可单独编辑的 FBX。示例飞机采用无挂载配置。

| 想学习的内容 | 在 Project 或 Inspector 中打开 | 可以尝试的改动 |
| --- | --- | --- |
| 外观和涂装 | [机体预制体](Art/BF-109F-2.prefab) · [机身底色](Art/Textures/Airframe.png) | 在底色副本上给一侧翼尖涂色，在预制体中检查方向。预制体记录了正常外观和备选状态的显隐。 |
| 舵面和起落架 | [气动预制体](BF-109F-2_DynamicsData.prefab) | 展开 **Dynamics**，查看 **Dynamic Reference Manager → Landing Gear** 与左右轮的节点引用。修改一侧放轮时间，重新打包后观察收放顺序。 |
| 座舱视点和仪表 | [Cockpit Data](Art/Cockpit/BF-109F-2_Cockpit.asset) · [座舱 FBX](Art/Cockpit/BF-109F-2_Cockpit.fbx) | 在 **Needles And Controls** 找到 `Z_Altimeter1`，查看 `Altitude` 通道、局部旋转轴和曲线。在 **Eye Position** 中将高度增加 0.03，重新打包，在座舱内比较仪表板位置。 |
| 指示灯和座舱遮挡 | 同一份 **Cockpit Data** | 在 **Lamps And Switched Parts** 找到 `Z_GearLGreen1` 的 `GearPosition` 区间。**Airframe Nodes Hidden From Inside** 控制进入座舱后隐藏的机体部件。 |

### 在 Unity 中检查修改

1. 用 Unity **2022.3.62f1** 打开 SDK 的 `UnityProject`。在 **FlightData → Dynamics Data** 中检查气动预制体，在 **Cockpit Data** 中检查座舱绑定。
2. 选中 **Sample-Bf109F2_FlightData**，点击 **打包资源 / Pack Asset**。Unity 根据配置生成外部和座舱两个运行时预制体。要继续调整，请编辑表格中列出的源资源。
3. 使用 **试驾载具 / Drive Vehicle In Editor** 进入 SDK 的载具试验场。观察两侧副翼和起落架收放，切入座舱后检查视点、指针和指示灯。
4. 制作可安装的模组时，在 Build Settings 中选择目标平台，然后选中 [Bf 109 打包流程](../ModManager/BuildPipline-Template-Bf109F2.asset)，点击 **Build Linked Objects to AssetBundle**。再选中[模组包配置](../ModManager/Template-Bf109F2.asset)，点击 **Package Mod Now**。Windows 输出在 `UnityProject/Build/Mod-Package/StandaloneWindows64/Template-Bf109F2/`。

### Working with the sample

Open **Sample-Bf109F2_FlightData** to follow the airframe, dynamics, hit box and first-person cockpit references. The exterior prefab sets the initial visibility of alternate meshes. In the dynamics prefab, compare the left and right control-surface links and the three articulated gear legs. In **Cockpit Data**, follow the altitude channel to `Z_Altimeter1`, or the gear-position switch to `Z_GearLGreen1`. Change one value and choose **Pack Asset**, then **Drive Vehicle In Editor** to inspect the result. For a Windows modpack, build the linked objects on the Bf 109 pipeline and choose **Package Mod Now** on its linked package. Give a new vehicle and mod their own identities when starting a separate project.

[Exterior preview](../../../Tutorials/Bf109F2/Exterior.jpg) · [Cockpit preview](../../../Tutorials/Bf109F2/Cockpit.jpg) · [Material sources and mesh measurements](../../../Tutorials/Bf109F2/MaterialSources/source.json)

本示例的低模机体、座舱和简化贴图改编自项目获授权使用的 IL-2 Bf 109 F-2 美术资源，已获准随公开模组 SDK 分发，供模组作者学习飞机配置。
