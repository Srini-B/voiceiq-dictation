# Provider key recovery, 2026-12-27

The 0.29.0 release review found two Settings failures. On the unchanged release branch (f69d96f0), Mac mini probes reproduced six failures on Mac and four on the iOS 27 Simulator. They exercised the extracted view actions and control conditions with synthetic keys and mocked validation and storage. Rejection and failed replacement hid saved-key actions. Failed approval of existing and newly saved keys left uploads blocked without clear retry instructions.

Mac now checks stored-key presence independently of validation feedback. On iOS, a rejected or failed replacement returns to the stored key’s actions immediately if a key remains. Cancel also lets people leave before saving. Both screens explain how to retry approval. This changes no Keychain format, upload gate or retry behavior. Reverting the views restores the old feedback without a migration.
