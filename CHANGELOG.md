# Changelog

## [0.6.0-rc.1](https://github.com/edlontech/dsxir/compare/dsxir-v0.6.0-rc...dsxir-v0.6.0-rc.1) (2026-12-01)


### ⚠ BREAKING CHANGES

* **lm:** requires sycophant ~> 0.10. Custom Dsxir.LM impls may now receive list message content when callers use media inputs.

### Features

* **adapter:** render media inputs as content parts ([554f715](https://github.com/edlontech/dsxir/commit/554f7154a2ec0ab7555d641729d3db1edbcdc532))
* Added support to ReqLLM ([674fb67](https://github.com/edlontech/dsxir/commit/674fb6726151ce84950a042ea6d43cf9ac30c749))
* **artifact:** persist media demos and placeholder media in KNN embed text ([d37af41](https://github.com/edlontech/dsxir/commit/d37af4162d6cbef704537acda939ce934eb98d52))
* **lm:** send media content parts through ReqLLM ([d1d776d](https://github.com/edlontech/dsxir/commit/d1d776d4d99d063f5a821aafa3729f0f956a8d5e))
* **lm:** send media content parts through Sycophant ([689938e](https://github.com/edlontech/dsxir/commit/689938e6db53e8bf2b94a5b903d567e4e50a24d1))
* **media:** add Dsxir.Image, Dsxir.File and Invalid.Input ([31a9c17](https://github.com/edlontech/dsxir/commit/31a9c17afdae941ca4f9bf35e56f78d4fce2dc3a))
* **predict:** validate media inputs before calling the LM ([8b13b23](https://github.com/edlontech/dsxir/commit/8b13b230cfd5b15e2d1805982180529effb57d82))
* **signature:** accept image and file input field types ([981eea4](https://github.com/edlontech/dsxir/commit/981eea491c17f00ec90a2bff6e06c661b71ec855))


### Bug Fixes

* **lm:** pass native Sycophant content parts through ([b3cb56e](https://github.com/edlontech/dsxir/commit/b3cb56e0d79a179e946d3b6b46a10dee26c4f7e3))
* **media:** redact data URLs and harden media rendering and decoding ([18159e8](https://github.com/edlontech/dsxir/commit/18159e80c60a9a9b7093f6fab940fed1b58917c9))
* **media:** redact data URLs case-insensitively ([0e2e261](https://github.com/edlontech/dsxir/commit/0e2e261514164ba8ab3f8fc63414db13b1fce8ed))
* **reACT:** Improved reAct tool parsing ([c941788](https://github.com/edlontech/dsxir/commit/c941788f450761cbb4634ec137f20d898114f4ec))
* **runtime_program:** encode scalar types in the parser grammar ([31781e9](https://github.com/edlontech/dsxir/commit/31781e9790ca6a687236f0192287d2f471dea7f6))
* **runtime_program:** match image and file type names when validating edges ([3bc2d28](https://github.com/edlontech/dsxir/commit/3bc2d2877c6699195da8e8c8cb26f1c10b9930de))
* **runtime_program:** preserve field order when reloading inline signatures ([5a4e6b6](https://github.com/edlontech/dsxir/commit/5a4e6b6ccccb47c6cd83b58a27a66c10b545fa7e))
* **simba:** keep non-string inputs when truncating demo fields ([54ea87b](https://github.com/edlontech/dsxir/commit/54ea87b98bf5db03cf126a2f51e95848619ae3ec))

## [0.6.0-rc](https://github.com/edlontech/dsxir/compare/dsxir-v0.5.0...dsxir-v0.6.0-rc) (2026-09-14)


### Features

* **runtime_program:** node_opts injection on the executor ([e11a325](https://github.com/edlontech/dsxir/commit/e11a325511f24ab7477fa7363911af9e51b52d66))
* **runtime_program:** opt-in atoms: :create mode for trusted hosts ([86b616d](https://github.com/edlontech/dsxir/commit/86b616da668a6a809cd58f4f5be6bc2459bb103a))
* **runtime_program:** per-node opts declared by predictor runtime_opts/0 ([f645773](https://github.com/edlontech/dsxir/commit/f645773b2cfff2332cdbd5dbd6aa10c50670be96))


### Bug Fixes

* **runtime_program:** keep opts keys and signature modules existing-only under atoms: :create ([4e5468f](https://github.com/edlontech/dsxir/commit/4e5468ff481812e86c50c9cdf2c5692677682d58))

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
