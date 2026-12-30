# Third-party notices

The root GPL license covers REZVIVO contributions. It does not relicense foreign
libraries, datasets or assets. Existing notices inside source files remain intact.

| Component | License / source | Handling |
| --- | --- | --- |
| Castle Game Engine | [LGPL 2.0 or later with static-linking exception](https://castle-engine.io/license) | Fetch the pinned commit from [our CGE fork](https://github.com/thpg/castle-engine/tree/rezvivo). Changes are committed on the `rezvivo` branch. Preserve upstream notices, including licenses of bundled subcomponents. |
| STERZO challenge-response table | [pycycling, MIT, copyright 2020 Zachary Bull](https://github.com/zacharyedwardbull/pycycling) | Full MIT notice preserved in rezvivo-osm-bckl/code/EliteSterzoChallenge.inc. |
| OpenBikeControl protocol specification | [MIT, copyright 2024 OpenBikeControl Protocol Contributors](https://github.com/OpenBikeControl/openbikecontrol-protocol) | Notice in LICENSES/OpenBikeControl-Protocol-MIT.txt; optional BLE interoperability only. No BikeControl application code or runtime dependency is included. |
| Free Pascal runtime | [Modified LGPL / linking exception](https://www.freepascal.org/faq.html#general-license) | Install compiler separately. |
| Streets GL textures and adapted rendering algorithms | [MIT, copyright 2020вЂ“2023 StrandedKitty](https://github.com/StrandedKitty/streets-gl/blob/dev/LICENSE) | Full notice in LICENSES/Streets-GL-MIT.txt. Exact texture matches are identified in dependencies/assets.json. |
| Audio ambiences | CC0; original sources and authors in data/audio/credits.json | Original REZVIVO cues use the project license. |
| Menu fonts | Their adjacent font license files | Keep those notices with redistributed fonts. |
| Moscow Garden Ring route | [© OpenStreetMap contributors, ODbL 1.0](https://www.openstreetmap.org/copyright) | The public route catalog includes the source attribution for this course. |
| MakeHuman head assets and shared portrait texture | CC0-1.0 asset data; no application code | The adapted head is part of the shared rider. Preserve data/licenses/makehuman/NOTICE.txt. |
| Spectator flags and geographic lookup | National flag artwork from country-flags, UCI mark owned by the Union Cycliste Internationale, Natural Earth public-domain map data | See rezvivo-osm-bckl/data/licenses/SpectatorFlags.txt. |
| Parked vehicle meshes (parked.lod.bin) | Comrade1280, Generic passenger car pack, CC BY 4.0 | Simplified meshes derived from the credited passenger car models. See rezvivo-osm-bckl/data/Osm3d/resources/vehicles/passenger_pack/ATTRIBUTION.txt. |
| Original Tripo models | Project-owned output, as confirmed by the owner | REZVIVO license; Tripo is a generation service, not a runtime library. |
| Lighthouse credit | CC BY 4.0 notice already supplied in data/license.txt | Preserve the credit; it does not license every model in the project. |
| Traffic models | Passenger and civil service packs by Comrade1280, CC BY 4.0 | Each pack includes its source, license and modifications in ATTRIBUTION.txt. |
| Vehicle audio | Engine recordings by qubodup, domasx2 and Dušan Oblak / Technical Museum of Slovenia / Work With Sounds | See data/audio/vehicles/LICENSES.txt and credits.json for the license and edits to each loop. |
| Other packaged textures/models | Per-file provenance in dependencies/assets.json | Unknowns are marked REVIEW rather than assigned an invented license. |

The runtime libraries are not vendored. Their upstream source links and exact
observed binary hashes are in dependencies/runtime.json. In particular, the
current OpenSSL 1.1.1 binaries need a GPL compatibility decision; the unversioned
SimpleBLE wrapper needs source/license identification or replacement. GPL source
publication and redistribution of the existing installer are separate decisions.

Map data downloaded during use is not part of this repository. OpenStreetMap
data remains subject to [ODbL and attribution](https://www.openstreetmap.org/copyright).
Elevation, map services and user-imported data retain their providers' terms.

Tripo's [terms](https://www.tripo3d.ai/terms) distinguish paid and free generation
rights. The owner confirmed the rider and helmet models as project-created;
retain generation/ownership evidence privately, not API keys or account exports.
