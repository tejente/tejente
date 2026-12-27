# Changelog

## [0.6.2](https://github.com/tejente/tejente/compare/v0.6.1...v0.6.2) (2026-12-27)


### Bug Fixes

* **knowledge:** set the scan of a vector search in its own transaction ([dae80b9](https://github.com/tejente/tejente/commit/dae80b9e93dc17371f911ab74b1f231c8570f1e2))
* **knowledge:** show a moved claim only in the area it was in at each date ([57f4289](https://github.com/tejente/tejente/commit/57f4289cbd4e432dde7506cf20e27def046d5c52))
* outlive a postgres that refuses connections ([81331d1](https://github.com/tejente/tejente/commit/81331d19a719f011a942e2ee28426cf53bed34c2))


### Performance Improvements

* **knowledge:** ask only for the documents, claims and handoffs that count ([efa3d0a](https://github.com/tejente/tejente/commit/efa3d0aeeeb25f704ac33437d074f2d53d443a10))
* **knowledge:** count what waits without loading it ([a09f2a1](https://github.com/tejente/tejente/commit/a09f2a1d5b3b117f04b8e2d756a3a4ce278d4b6d))
* **knowledge:** read only the work and the claims in dispute that are shown ([7bdebe2](https://github.com/tejente/tejente/commit/7bdebe24216d1aefaa563e360f39305db8edd660))
* **knowledge:** read the tray, the deposits and the like gaps by what they need ([a7a69a0](https://github.com/tejente/tejente/commit/a7a69a0ddc88a359da41adb752b08a5a842de17d))
* **web:** refresh a screen once for the notices that wait together ([ae18a69](https://github.com/tejente/tejente/commit/ae18a697d1f917050166b51f7ce4f2d62e9ba7ec))

## [0.6.1](https://github.com/tejente/tejente/compare/v0.6.0...v0.6.1) (2026-12-26)


### Bug Fixes

* **knowledge:** make the scheduled processes take turns ([#61](https://github.com/tejente/tejente/issues/61)) ([7f7c8f8](https://github.com/tejente/tejente/commit/7f7c8f8e4062db84931fd9838158bb6136bf87c9))

## [0.6.0](https://github.com/tejente/tejente/compare/v0.5.0...v0.6.0) (2026-12-26)


### Features

* **deploy:** install tejente with one command and operate it ([#43](https://github.com/tejente/tejente/issues/43)) ([1eb6cc0](https://github.com/tejente/tejente/commit/1eb6cc05862c1476968ad4d2b07a0069e2b05462))
* **deploy:** production docker compose with https ([#40](https://github.com/tejente/tejente/issues/40)) ([f3ce183](https://github.com/tejente/tejente/commit/f3ce18355a89cbd8d161c52e306ce8eeda031b7c))
* **deploy:** update, roll back, back up and restore with the tejente command ([#46](https://github.com/tejente/tejente/issues/46)) ([75ea839](https://github.com/tejente/tejente/commit/75ea839687a1192ceffc808703031bd4a05ab50f))
* instance first admin, mail over smtp and per network, instance menu (sprint-105 to sprint-111) ([#49](https://github.com/tejente/tejente/issues/49)) ([e6da4f6](https://github.com/tejente/tejente/commit/e6da4f63f188c226de49cd57de5c5412e0ccc960))
* **knowledge:** cite the page of a document in each claim link ([#31](https://github.com/tejente/tejente/issues/31)) ([e7f026c](https://github.com/tejente/tejente/commit/e7f026ca2f14c49eb51f44e0f7292889e88392d0))
* **knowledge:** copy a disk vault to s3 and remove the local copy ([#42](https://github.com/tejente/tejente/issues/42)) ([83e820b](https://github.com/tejente/tejente/commit/83e820b005a0a00a33fa38b34a52e12211c16ab9))
* **knowledge:** keep the vault files in an optional s3 bucket ([#36](https://github.com/tejente/tejente/issues/36)) ([1b0e09d](https://github.com/tejente/tejente/commit/1b0e09d72f231d3d8684026499cc2b1b9d40e587))
* **knowledge:** read pdf files that carry text ([#32](https://github.com/tejente/tejente/issues/32)) ([91c8e45](https://github.com/tejente/tejente/commit/91c8e458e88433ceebbcbbd601fe31cbdd021052))
* **knowledge:** share s3 uploads in parts between several servers ([#39](https://github.com/tejente/tejente/issues/39)) ([6546fab](https://github.com/tejente/tejente/commit/6546fab02d27346b95b373500d030164a8074247))
* **knowledge:** show the citations of a claim with their page ([#35](https://github.com/tejente/tejente/issues/35)) ([71e07a5](https://github.com/tejente/tejente/commit/71e07a59d4f2e1e8d72d795bb927152ee0fdc744))
* legal texts published on the web and their acceptance (sprint-120, sprint-121) ([#52](https://github.com/tejente/tejente/issues/52)) ([e7aa775](https://github.com/tejente/tejente/commit/e7aa7755262390ac2e52c5126df00c9406d1b1f1))
* mcp events and workflow mail (sprint-122 to sprint-126) ([#53](https://github.com/tejente/tejente/issues/53)) ([d89f15a](https://github.com/tejente/tejente/commit/d89f15a0c7e4d4d8f95a16f87b9e455da2049811))
* open registration and own openrouter key per network (sprint-114 to sprint-118) ([#51](https://github.com/tejente/tejente/issues/51)) ([a7fc2f8](https://github.com/tejente/tejente/commit/a7fc2f81ee28be5346d55b3840329c77c7c8cde8))
* refuse to lose a system address without the trust permission (sprint-130) ([#56](https://github.com/tejente/tejente/issues/56)) ([5e42b37](https://github.com/tejente/tejente/commit/5e42b3710fcf0a154aacb04499ea389deb517de1))
* **sprint:** area map and pending diagrams ([#19](https://github.com/tejente/tejente/issues/19)) ([e2c67d7](https://github.com/tejente/tejente/commit/e2c67d7f8e5bfe3dee4785ddc880b5cade69c3ee))
* **sprint:** chunked custody upload with block encryption ([#21](https://github.com/tejente/tejente/issues/21)) ([5e447b7](https://github.com/tejente/tejente/commit/5e447b72a6577419a6cd1550552df2b7cbcbbbaa))
* **sprint:** configurable custody limits and upload guide ([#20](https://github.com/tejente/tejente/issues/20)) ([3b2c09b](https://github.com/tejente/tejente/commit/3b2c09bcd7646421775661e14aafa49c6f0b63a4))
* **sprint:** derive mcp input from the tool schemas ([#22](https://github.com/tejente/tejente/issues/22)) ([bc330e1](https://github.com/tejente/tejente/commit/bc330e199b2091fe6c2633dc1ca4651d55aa969f))
* **sprint:** keep and share a link in custody (sprint-075) ([#23](https://github.com/tejente/tejente/issues/23)) ([176b090](https://github.com/tejente/tejente/commit/176b09049f8b724809c73ed0452cf22ac3d69b5f))
* **sprint:** server-rendered diagrams of workflows and cases ([#18](https://github.com/tejente/tejente/issues/18)) ([8b0dda6](https://github.com/tejente/tejente/commit/8b0dda6d4398cc0bfb8d570d6eca6f54f91219b0))
* **web:** add the onboarding of the installation and of its first network ([#45](https://github.com/tejente/tejente/issues/45)) ([85d88f7](https://github.com/tejente/tejente/commit/85d88f7388609713e753d51a6ae9c3a7a6a8e7e4))
* **web:** network home as a grid menu instead of the top section bar ([#47](https://github.com/tejente/tejente/issues/47)) ([04a684d](https://github.com/tejente/tejente/commit/04a684df45d5f10785dce828c28c86f0817e9195))
* **web:** refuse the fields of another action in the mcp tools ([#30](https://github.com/tejente/tejente/issues/30)) ([44eb13f](https://github.com/tejente/tejente/commit/44eb13f5a5880bf7242d5f3a8cc2b25956d5aabd))
* **web:** request a secret from the web or the secret tool ([#38](https://github.com/tejente/tejente/issues/38)) ([936a1ad](https://github.com/tejente/tejente/commit/936a1adc513d904404c4e20968a20b6c66574744))
* **web:** send a one-time secret encrypted in the browser ([#37](https://github.com/tejente/tejente/issues/37)) ([fcfcc95](https://github.com/tejente/tejente/commit/fcfcc95c43eabac2f83e9b6d911c5e2546d315d7))


### Bug Fixes

* damaged files, ingest, webhooks and rows of deleted networks (sprint-112, sprint-113) ([#50](https://github.com/tejente/tejente/issues/50)) ([80f7d53](https://github.com/tejente/tejente/commit/80f7d532b3fabbd0706f7c3c079b665709b64fa1))
* explain install mistakes and add a docker compose quick start ([#55](https://github.com/tejente/tejente/issues/55)) ([3ebc2fb](https://github.com/tejente/tejente/commit/3ebc2fbf1719dfe79bf40ee467198c65cd741595))
* **knowledge:** filter work search by area ([#26](https://github.com/tejente/tejente/issues/26)) ([6b06f9f](https://github.com/tejente/tejente/commit/6b06f9ff7cb157ef95118160d1400b3ee93de17d))
* **knowledge:** purge names with any letter and complete the contract suite ([#27](https://github.com/tejente/tejente/issues/27)) ([5041f1d](https://github.com/tejente/tejente/commit/5041f1dded9e004db7cadf3e088e59914dcead3d))
* mcp deliveries, token revocation and secrets in the log (sprint-119, sprint-127 to sprint-129) ([#54](https://github.com/tejente/tejente/issues/54)) ([cd8669b](https://github.com/tejente/tejente/commit/cd8669b836c454ec036ec71fe20ed907f94d6ad3))
* remove files of deleted networks, answer vault failures and deliver webhooks once ([#48](https://github.com/tejente/tejente/issues/48)) ([2feea64](https://github.com/tejente/tejente/commit/2feea6439e29b52a2b61708dd917fa5fababf0c0))

## [0.5.0](https://github.com/tejente/tejente/compare/v0.4.0...v0.5.0) (2026-12-20)


### Features

* **lists:** pages of up to 100 with total and nextCursor ([#13](https://github.com/tejente/tejente/issues/13)) ([c9bd31c](https://github.com/tejente/tejente/commit/c9bd31c62fcc5cdf4f9bd6a10f88e74c90772d60))
* **pending:** filter workflow phase works by phase in pending and work search ([#12](https://github.com/tejente/tejente/issues/12)) ([df03bd8](https://github.com/tejente/tejente/commit/df03bd83725f225b7d10c1d857f8f45e99c36ac7))
* **skill:** a network skill with no area, governed by admins ([#7](https://github.com/tejente/tejente/issues/7)) ([47d2681](https://github.com/tejente/tejente/commit/47d26812b47388e3a54702ccb03b5cb65d3312a8))
* **skill:** skill setup and setup-update for the network skill ([#9](https://github.com/tejente/tejente/issues/9)) ([9fbc194](https://github.com/tejente/tejente/commit/9fbc194e77204c88461343aad2bb849238277f09))
* **skill:** the network skill is born with the network and upgrades with the release ([#8](https://github.com/tejente/tejente/issues/8)) ([e1cc081](https://github.com/tejente/tejente/commit/e1cc081542f089bae801ba139e5b12b654ca797f))
* **skill:** whoami and pending discover a missing or old network skill ([#10](https://github.com/tejente/tejente/issues/10)) ([3c8ef48](https://github.com/tejente/tejente/commit/3c8ef48797d419a88b9e9d4e55946f7ad0a9c551))
* **work:** assign works to agents and claim them under a lease ([#1](https://github.com/tejente/tejente/issues/1)) ([89d39d5](https://github.com/tejente/tejente/commit/89d39d5decdc5d38e5ea67a140682d6ddd0578b6))
* **workflow:** resume a stuck case and list it in pending ([#11](https://github.com/tejente/tejente/issues/11)) ([23d2edd](https://github.com/tejente/tejente/commit/23d2edda6b5e8e7415c468ee6413b55d5991a5a1))
* **workflows:** case timing, blocked routes and the case panel ([#4](https://github.com/tejente/tejente/issues/4)) ([ed77814](https://github.com/tejente/tejente/commit/ed77814464171e971655cfe9fab263caceaf6fa0))
* **workflows:** cases that advance phase by phase on close ([#3](https://github.com/tejente/tejente/issues/3)) ([2be0c64](https://github.com/tejente/tejente/commit/2be0c6481d2db4b881b0ab483410db8a1f34b798))
* **workflows:** workflow templates per area, approved by the owner ([#2](https://github.com/tejente/tejente/issues/2)) ([66a92d1](https://github.com/tejente/tejente/commit/66a92d14e4d5b239efd9944dd3d364989cc8b1a7))


### Bug Fixes

* **mcp:** accept skill_update in the pending types filter ([#6](https://github.com/tejente/tejente/issues/6)) ([8ba5a08](https://github.com/tejente/tejente/commit/8ba5a08ed01e55ecf4af6f7160bd42b63435f2b8))
