# Licences in this folder

The code in `Engine/` is licensed under the GNU Lesser General Public License, version 2.1 or (at your option) any later version. See [LICENSE](LICENSE). The rest of Basalt is under the GPL-3.0, see [../LICENSE](../LICENSE).

## Modified Wine files

`dx12/ntdll.so` is built from the Wine 11.23 source. `dx12/ntdll.dll` is taken from a prebuilt Wine Staging 11.23. Both carry the changes in this folder:

- Wine source: https://dl.winehq.org/wine/source/11.x/wine-11.23.tar.xz
- Staging patches, for `ntdll.dll`: https://github.com/wine-staging/wine-staging/tree/v11.23
- Prebuilt Wine Staging, for `ntdll.dll`: https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.23
- Our changes: [wine-d3dmetal.patch](wine-d3dmetal.patch) for `ntdll.so`, [patch-ntdll.py](patch-ntdll.py) for `ntdll.dll`
- Build commands and checksums: [README.md](README.md), sections "DirectX 12" and "Готовые файлы"; [dx12/SHA256SUMS](dx12/SHA256SUMS)

Wine is copyright (c) 1993-2026 the Wine project authors.

## Not covered by these licences

- `dx12/License.rtf` and `dx12/Acknowledgements.rtf` are Apple's texts for the Game Porting Toolkit. They are here so that people can read them before installing it. The toolkit itself is not part of Basalt: each user gets it from Apple under Apple's terms.
- Wine, DXMT and Steam are downloaded from their own publishers during setup and keep their own licences.
