# Changelog

## [0.6.0](https://github.com/edlontech/dsxir/compare/dsxir-v0.5.0...dsxir-v0.6.0) (2026-11-30)


### ⚠ BREAKING CHANGES

* **lm:** requires sycophant ~> 0.10. Custom Dsxir.LM impls may now receive list message content when callers use media inputs.

### Features

* **adapter:** render media inputs as content parts ([87f6d9a](https://github.com/edlontech/dsxir/commit/87f6d9adf417be55cc47016818e80b05cdcc567d))
* Added support to ReqLLM ([5fe9929](https://github.com/edlontech/dsxir/commit/5fe99296f3ec2b58e97c1ea60c3049b26a202331))
* **artifact:** persist media demos and placeholder media in KNN embed text ([cee432e](https://github.com/edlontech/dsxir/commit/cee432e00a1be44224d6608564485b3988cc891f))
* **lm:** send media content parts through ReqLLM ([837f4d7](https://github.com/edlontech/dsxir/commit/837f4d76e1acc63f9ce8f3e22add83936d93d7f3))
* **lm:** send media content parts through Sycophant ([1427879](https://github.com/edlontech/dsxir/commit/14278795514566d4e0470101c4d111f6139d40e0))
* **media:** add Dsxir.Image, Dsxir.File and Invalid.Input ([01a90a8](https://github.com/edlontech/dsxir/commit/01a90a8c505e7f922d9fcc71182edf255dc56b00))
* **predict:** validate media inputs before calling the LM ([7c77c67](https://github.com/edlontech/dsxir/commit/7c77c67ae300fedcb09019d58b2dd7ff46616c0f))
* **runtime_program:** node_opts injection on the executor ([e11a325](https://github.com/edlontech/dsxir/commit/e11a325511f24ab7477fa7363911af9e51b52d66))
* **runtime_program:** opt-in atoms: :create mode for trusted hosts ([86b616d](https://github.com/edlontech/dsxir/commit/86b616da668a6a809cd58f4f5be6bc2459bb103a))
* **runtime_program:** per-node opts declared by predictor runtime_opts/0 ([f645773](https://github.com/edlontech/dsxir/commit/f645773b2cfff2332cdbd5dbd6aa10c50670be96))
* **signature:** accept image and file input field types ([4e57a8b](https://github.com/edlontech/dsxir/commit/4e57a8b6214ee5ec8d8219f3bda259c3e7043a67))


### Bug Fixes

* **lm:** pass native Sycophant content parts through ([f71dda4](https://github.com/edlontech/dsxir/commit/f71dda48c9e63a906a384ed57d320c7fac6a8eea))
* **media:** redact data URLs and harden media rendering and decoding ([f2122ae](https://github.com/edlontech/dsxir/commit/f2122aeb66852612a22f3e8b23b4f97b8b6939f2))
* **media:** redact data URLs case-insensitively ([83b6b80](https://github.com/edlontech/dsxir/commit/83b6b800db4875d40c7b3c83e01c6c63f6e975dc))
* **reACT:** Improved reAct tool parsing ([c941788](https://github.com/edlontech/dsxir/commit/c941788f450761cbb4634ec137f20d898114f4ec))
* **runtime_program:** encode scalar types in the parser grammar ([5e545de](https://github.com/edlontech/dsxir/commit/5e545de9432d3b197e1c3ca235a15dad613a774f))
* **runtime_program:** keep opts keys and signature modules existing-only under atoms: :create ([4e5468f](https://github.com/edlontech/dsxir/commit/4e5468ff481812e86c50c9cdf2c5692677682d58))
* **runtime_program:** match image and file type names when validating edges ([738a8ed](https://github.com/edlontech/dsxir/commit/738a8ed2428029e515befa918b57dc90a64e2f5f))
* **runtime_program:** preserve field order when reloading inline signatures ([0b3cab3](https://github.com/edlontech/dsxir/commit/0b3cab33710b557e8fc724210061cdb3dafd1086))
* **simba:** keep non-string inputs when truncating demo fields ([0c1de0f](https://github.com/edlontech/dsxir/commit/0c1de0f6afd92ce3dcc5381b64a14181c5a40d92))

## [0.5.0](https://github.com/edlontech/dsxir/compare/dsxir-v0.4.0...dsxir-v0.5.0) (2026-06-30)


### Features

* **simba:** port DSPy SIMBA optimizer ([7e0e4fa](https://github.com/edlontech/dsxir/commit/7e0e4fa33cf76a8fdaa71f32f82576ae354d1cc6))
* **streaming:** provider-neutral chunks, field-level streaming, and lazy Dsxir.stream/4 ([97fc431](https://github.com/edlontech/dsxir/commit/97fc4315523a53e0a6ad3967ac33b01582881395))


### Bug Fixes

* Fixed credo ([c011b93](https://github.com/edlontech/dsxir/commit/c011b9385137ef3ff4afb7d0d8aa9892f5510f51))
* Fixed format and some doctor issues ([c9550d4](https://github.com/edlontech/dsxir/commit/c9550d4755e93f0f55b03d3a0cb6fd91e74d4761))

## [0.4.0](https://github.com/edlontech/dsxir/compare/dsxir-v0.3.0...dsxir-v0.4.0) (2026-05-27)


### Features

* **cost:** add Dsxir.Cost value type with run and training cost tracking ([32296dd](https://github.com/edlontech/dsxir/commit/32296ddff56a65563396fe2149953c3f1941cd8c))
* **predictor:** add BestOfN and Refine reward-sampling wrappers ([4f77cc6](https://github.com/edlontech/dsxir/commit/4f77cc6fa93cf641ab07385aaf1241d822217920))
* **predictor:** add MultiChainComparison and Ensemble composition modules ([2a4473a](https://github.com/edlontech/dsxir/commit/2a4473a9b3bbaac2d5fb929033d5087d1c2adcb2))


### Bug Fixes

* Fixed history encoding to file ([718f643](https://github.com/edlontech/dsxir/commit/718f6433cd0b6966917c3cae68c255d14c39d16d))
* Fixed Sycophant warning ([499d07d](https://github.com/edlontech/dsxir/commit/499d07d55f28180266daca1fdcba2732952e0fbd))
* Improve copro performance ([5bf2634](https://github.com/edlontech/dsxir/commit/5bf263407343ccf99afc6a2d97e74f887e8feae7))
* Resolve inline signature atoms with existing-atom mode ([b0db763](https://github.com/edlontech/dsxir/commit/b0db76399c656bdb6f42a77d6b77209118d45187))

## [0.3.0](https://github.com/edlontech/dsxir/compare/dsxir-v0.2.0...dsxir-v0.3.0) (2026-05-25)


### Features

* **copro:** add COPRO optimizer ([c38747a](https://github.com/edlontech/dsxir/commit/c38747a28e174dfcc6de35a42569a9b48fdc2390))
* **pot:** add Program of Thought and CodeAct predictors ([9dda142](https://github.com/edlontech/dsxir/commit/9dda142cfc22df3edb963384ae3a66fd845b29af))


### Bug Fixes

* Improved errors feedback ([dd86ef4](https://github.com/edlontech/dsxir/commit/dd86ef4815e4f738152371fb0e9d8b7091d16bc7))

## [0.2.0](https://github.com/edlontech/dsxir/compare/dsxir-v0.1.0...dsxir-v0.2.0) (2026-05-20)

### Features

* add KNNFewShot optimizer for per-call dynamic demo selection ([fc0a058](https://github.com/edlontech/dsxir/commit/fc0a058de24e034a492846f00840716e101ebfa1))
* add MIPROv2 optimizer with TPE search and grounded proposer ([fc8edea](https://github.com/edlontech/dsxir/commit/fc8edea44e9bb9299b8c818e85a9720086fa6f68))
* add OptimizerSession with checkpointing, pause/resume, and MIPROv2/BFS retrofit ([b67e2c6](https://github.com/edlontech/dsxir/commit/b67e2c6fdf856fe20ee960b5e0a23b738a701ab2))
* add runtime programs ([b162b3d](https://github.com/edlontech/dsxir/commit/b162b3d3a3899f492059dd9444b44b4a4e4aae65))
* **gepa:** add reflective Pareto-frontier optimizer ([0edcd58](https://github.com/edlontech/dsxir/commit/0edcd58dad4263d5179c24c43e573a8d3faa4038))
* make sycophant optional ([ec2609d](https://github.com/edlontech/dsxir/commit/ec2609def76043cecae02f6fef3d138147f7d531))


### Bug Fixes

* **settings:** make run/2 globals override process-local ([c49c0ab](https://github.com/edlontech/dsxir/commit/c49c0ab345f509fa37e156bb3f85c6612a22f5e6))

## [0.1.0](https://github.com/edlontech/dsxir/compare/dsxir-v0.0.1...dsxir-v0.1.0) (2026-05-13)


### Features

* Added inspect protocol for the project structures ([cc707d3](https://github.com/edlontech/dsxir/commit/cc707d308879192a2b95e14d157872b562ecd7fa))
* evaluate, optimizer, and save/load ([f5c0cce](https://github.com/edlontech/dsxir/commit/f5c0cce79cba3c7014cc4bde68c9ab82ea2e581b))
* Implement CallContext, Quirks validation and Docs ([2d3bc8f](https://github.com/edlontech/dsxir/commit/2d3bc8f1f8c5c2b4c5dc101aeea79bc7dd41b129))
* Implemented Object x Chat responses ([1c884f0](https://github.com/edlontech/dsxir/commit/1c884f09868b6df351263944006c996fe9b86c41))
* Implementing History ([d426fbc](https://github.com/edlontech/dsxir/commit/d426fbc19726bd92de7e0d7746605b07e7d05350))
* Implementing predictors and signatures ([9df1546](https://github.com/edlontech/dsxir/commit/9df15463987d2473302a7aca0d014756ee0b5d39))
* Implementing Sycophant responses ([ecd9597](https://github.com/edlontech/dsxir/commit/ecd9597bfe2ae76d37d272bda5764c37aecb3179))
* Improved Errors ([d8a8a4d](https://github.com/edlontech/dsxir/commit/d8a8a4d85ac751fb10a6dc1e18937b1d661ef898))
* Initial Structure ([5ae36d0](https://github.com/edlontech/dsxir/commit/5ae36d08af310732cea42b62e6f377ac84d46c55))
* react predictor, tool primitive, history value type, embed callback, in-memory retriever ([7e97415](https://github.com/edlontech/dsxir/commit/7e97415ddbb361464478b0cf856fa8e19e0159ed))
* trace, with_trace, and BootstrapFewShot optimizer ([7ce2c12](https://github.com/edlontech/dsxir/commit/7ce2c1282396cf96c0ddaaf8b4a9eba4ecc682ff))


### Bug Fixes

* Fixed formatter for the DSL ([2edfd72](https://github.com/edlontech/dsxir/commit/2edfd725d8e6db6f774562f2756fe938748a293f))
* per-predictor demo slotting and CoT/ReAct save-load ([e6f5c34](https://github.com/edlontech/dsxir/commit/e6f5c3471cfa970e5f56171abe465db11351167b))
