# Synthetic tutorial protocol fixtures

These are synthetic tutorial inputs, not native recognition accuracy evidence.
The historical datasets and Yuuka image/evidence are exact copies of the sealed
XB handoffs. Their original debug paths remain intact. Tests must use these
tracked paths so a fresh checkout does not depend on local debug artifacts.

- `dataset-v1.json`: original FD-183 content, historical.
- `dataset-v2.json`: content revision 2 (54+2 approved inventory, previous10,
  three-priority example); historical and immutable.
- `dataset-v3.json`: current content revision 3. Maki's passive `skill2` and sub
  `skill3` are 1 in both previous and replay states, matching the existing CF
  script override and stage1 targets. Normal `skill1` stays 4. All other v2
  content is unchanged; `dataset_version` remains `tutorial-v1`.
- `yuuka-fallback-evidence.json` and `yuuka-synthetic-basic-info.png`: labeled
  synthetic fallback example, not a game capture or inverse-calculation result.

The startup migration examples are at
`../startup_user_data_v1_examples.json`. Runtime tutorial replay uses the separate
packaged synthetic evidence under `backend/data/tutorial/v1/`, never real samples
or installed game assets. The Python integration test checks these copies agree.
