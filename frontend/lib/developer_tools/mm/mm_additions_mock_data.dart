// 생성 파일 — 손으로 고치지 않는다. MMC 학생 추가 계약 초안 5 예시(`developer-tools-metadata-additions-v1.fixtures.json`)
// 가운데 Mock 출처가 쓰는 7건을 그대로 옮겼다(시험 `mm_additions_decoder_test.dart`가 예시 파일과 같은지 대조한다).
// 다시 만들기: CF R-39 작업 폴더의 `gen_mock_data.py`.

/// Mock 출처의 시작 자료(계약 예시 그대로).
const mmAdditionsMockFixtureJson = r'''
{
  "draft": 5,
  "cases": [
    {
      "id": "form_get_new",
      "method": "metadata.manager.update.candidates.student.form.get",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.form.get",
        "params": {
          "candidate_id": "cand.student.10003"
        }
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "partial",
          "snapshot_id": "c0ca42f8f6a5ad575369fec243e1e457a8dc4f98f6477e8b7365b5a7aff6eb08",
          "state_revision": null,
          "data": {
            "candidate_id": "cand.student.10003",
            "character_id": 10003,
            "to_version_id": "jp-1.74.0-5f0c1a2b",
            "helper": {
              "label": "合成テスト生徒",
              "dev_name": "CH0350",
              "school_raw": "Abydos",
              "school_label": "아비도스",
              "portrait": null
            },
            "rules": {
              "id_pattern": "^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$",
              "id_min_length": 2,
              "id_max_length": 32,
              "machine_pattern": "^(jp|ch|cand)_[0-9]+$",
              "taken_ids": [
                "aru",
                "hoshino",
                "hoshino_swimsuit",
                "shiroko",
                "tester"
              ],
              "taken_display_names": [
                "시로코",
                "시험 학생",
                "아루",
                "호시노",
                "호시노(수영복)"
              ],
              "aliases": [],
              "blocked": [
                "수영복",
                "swimsuit"
              ],
              "blocked_verified": false,
              "costumes": [
                {
                  "segment": "swimsuit",
                  "variant": "수영복",
                  "count": 1
                }
              ],
              "batch_ids": [],
              "students": [
                {
                  "id": "aru",
                  "display_name": "아루",
                  "group": "아루"
                },
                {
                  "id": "hoshino",
                  "display_name": "호시노",
                  "group": "호시노"
                },
                {
                  "id": "hoshino_swimsuit",
                  "display_name": "호시노(수영복)",
                  "group": "호시노"
                },
                {
                  "id": "shiroko",
                  "display_name": "시로코",
                  "group": "시로코"
                },
                {
                  "id": "tester",
                  "display_name": "시험 학생",
                  "group": null
                }
              ],
              "screen_checkable": [
                "id_shape",
                "id_machine_form",
                "id_taken",
                "id_alias",
                "id_blocked",
                "id_costume_only",
                "id_batch_duplicate",
                "name_shape",
                "name_taken"
              ]
            },
            "approval": null,
            "phase": "candidate",
            "can_approve": {
              "enabled": true,
              "disabled_reason": null
            },
            "can_hold": {
              "enabled": false,
              "disabled_reason": "승인한 뒤에만 보류할 수 있습니다."
            }
          },
          "unavailable_reasons": [
            "blocked_standalone_review_pending"
          ]
        }
      }
    },
    {
      "id": "form_get_approved",
      "method": "metadata.manager.update.candidates.student.form.get",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.form.get",
        "params": {
          "candidate_id": "cand.student.10003"
        }
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "partial",
          "snapshot_id": "13241f550f692b2f8a9595e81977398118090bbd6a4398c7905b75bd33559959",
          "state_revision": null,
          "data": {
            "candidate_id": "cand.student.10003",
            "character_id": 10003,
            "to_version_id": "jp-1.74.0-5f0c1a2b",
            "helper": {
              "label": "合成テスト生徒",
              "dev_name": "CH0350",
              "school_raw": "Abydos",
              "school_label": "아비도스",
              "portrait": null
            },
            "rules": {
              "id_pattern": "^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$",
              "id_min_length": 2,
              "id_max_length": 32,
              "machine_pattern": "^(jp|ch|cand)_[0-9]+$",
              "taken_ids": [
                "aru",
                "hoshino",
                "hoshino_swimsuit",
                "shiroko",
                "tester"
              ],
              "taken_display_names": [
                "시로코",
                "시험 학생",
                "아루",
                "호시노",
                "호시노(수영복)"
              ],
              "aliases": [],
              "blocked": [
                "수영복",
                "swimsuit"
              ],
              "blocked_verified": false,
              "costumes": [
                {
                  "segment": "swimsuit",
                  "variant": "수영복",
                  "count": 1
                }
              ],
              "batch_ids": [],
              "students": [
                {
                  "id": "aru",
                  "display_name": "아루",
                  "group": "아루"
                },
                {
                  "id": "hoshino",
                  "display_name": "호시노",
                  "group": "호시노"
                },
                {
                  "id": "hoshino_swimsuit",
                  "display_name": "호시노(수영복)",
                  "group": "호시노"
                },
                {
                  "id": "shiroko",
                  "display_name": "시로코",
                  "group": "시로코"
                },
                {
                  "id": "tester",
                  "display_name": "시험 학생",
                  "group": null
                }
              ],
              "screen_checkable": [
                "id_shape",
                "id_machine_form",
                "id_taken",
                "id_alias",
                "id_blocked",
                "id_costume_only",
                "id_batch_duplicate",
                "name_shape",
                "name_taken"
              ]
            },
            "approval": {
              "candidate_id": "cand.student.10003",
              "character_id": 10003,
              "state": "approved",
              "student_id": "shiroko_swimsuit",
              "display_name": "시로코(수영복)",
              "group": "시로코",
              "variant": "수영복",
              "has_favorite_item": "no",
              "reason": null,
              "recorded_at": "2026-12-06T03:04:05Z",
              "subject_valid": true,
              "phase": "candidate",
              "kr_release": null
            },
            "phase": "candidate",
            "can_approve": {
              "enabled": true,
              "disabled_reason": null
            },
            "can_hold": {
              "enabled": true,
              "disabled_reason": null
            }
          },
          "unavailable_reasons": [
            "blocked_standalone_review_pending"
          ]
        }
      }
    },
    {
      "id": "form_get_awaiting_install",
      "method": "metadata.manager.update.candidates.student.form.get",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.form.get",
        "params": {
          "candidate_id": "cand.student.20063"
        }
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "partial",
          "snapshot_id": "c28985211bbf5befc80a9e167ba7fff4f46ac46d1e11888603bf21f2a4ee7f86",
          "state_revision": null,
          "data": {
            "candidate_id": "cand.student.20063",
            "character_id": 20063,
            "to_version_id": "jp-1.74.0-5f0c1a2b",
            "helper": {
              "label": "合成テスト生徒",
              "dev_name": "CH0350",
              "school_raw": "Abydos",
              "school_label": "아비도스",
              "portrait": null
            },
            "rules": {
              "id_pattern": "^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$",
              "id_min_length": 2,
              "id_max_length": 32,
              "machine_pattern": "^(jp|ch|cand)_[0-9]+$",
              "taken_ids": [
                "aru",
                "hoshino",
                "hoshino_swimsuit",
                "shiroko",
                "tester"
              ],
              "taken_display_names": [
                "시로코",
                "시험 학생",
                "아루",
                "호시노",
                "호시노(수영복)"
              ],
              "aliases": [],
              "blocked": [
                "수영복",
                "swimsuit"
              ],
              "blocked_verified": false,
              "costumes": [
                {
                  "segment": "swimsuit",
                  "variant": "수영복",
                  "count": 1
                }
              ],
              "batch_ids": [],
              "students": [
                {
                  "id": "aru",
                  "display_name": "아루",
                  "group": "아루"
                },
                {
                  "id": "hoshino",
                  "display_name": "호시노",
                  "group": "호시노"
                },
                {
                  "id": "hoshino_swimsuit",
                  "display_name": "호시노(수영복)",
                  "group": "호시노"
                },
                {
                  "id": "shiroko",
                  "display_name": "시로코",
                  "group": "시로코"
                },
                {
                  "id": "tester",
                  "display_name": "시험 학생",
                  "group": null
                }
              ],
              "screen_checkable": [
                "id_shape",
                "id_machine_form",
                "id_taken",
                "id_alias",
                "id_blocked",
                "id_costume_only",
                "id_batch_duplicate",
                "name_shape",
                "name_taken"
              ]
            },
            "approval": {
              "candidate_id": "cand.student.20063",
              "character_id": 20063,
              "state": "approved",
              "student_id": "kei",
              "display_name": "케이",
              "group": "케이",
              "variant": null,
              "has_favorite_item": "no",
              "reason": null,
              "recorded_at": "2026-12-06T03:04:05Z",
              "subject_valid": true,
              "phase": "awaiting_install",
              "kr_release": null
            },
            "phase": "awaiting_install",
            "can_approve": {
              "enabled": true,
              "disabled_reason": null
            },
            "can_hold": {
              "enabled": true,
              "disabled_reason": null
            }
          },
          "unavailable_reasons": [
            "blocked_standalone_review_pending"
          ]
        }
      }
    },
    {
      "id": "form_get_installed",
      "method": "metadata.manager.update.candidates.student.form.get",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.form.get",
        "params": {
          "candidate_id": "cand.student.10001"
        }
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "partial",
          "snapshot_id": "6376debc2153a2cff42a640cbb4a30d3ead2049eef66307a7a320052df75b6d7",
          "state_revision": null,
          "data": {
            "candidate_id": "cand.student.10001",
            "character_id": 10001,
            "to_version_id": "jp-1.74.0-5f0c1a2b",
            "helper": {
              "label": "合成テスト生徒",
              "dev_name": "CH0350",
              "school_raw": "Abydos",
              "school_label": "아비도스",
              "portrait": null
            },
            "rules": {
              "id_pattern": "^[a-z][a-z0-9]*(?:_[a-z0-9]+)*$",
              "id_min_length": 2,
              "id_max_length": 32,
              "machine_pattern": "^(jp|ch|cand)_[0-9]+$",
              "taken_ids": [
                "aru",
                "hoshino",
                "hoshino_swimsuit",
                "shiroko",
                "tester"
              ],
              "taken_display_names": [
                "시로코",
                "시험 학생",
                "아루",
                "호시노",
                "호시노(수영복)"
              ],
              "aliases": [],
              "blocked": [
                "수영복",
                "swimsuit"
              ],
              "blocked_verified": false,
              "costumes": [
                {
                  "segment": "swimsuit",
                  "variant": "수영복",
                  "count": 1
                }
              ],
              "batch_ids": [],
              "students": [
                {
                  "id": "aru",
                  "display_name": "아루",
                  "group": "아루"
                },
                {
                  "id": "hoshino",
                  "display_name": "호시노",
                  "group": "호시노"
                },
                {
                  "id": "hoshino_swimsuit",
                  "display_name": "호시노(수영복)",
                  "group": "호시노"
                },
                {
                  "id": "shiroko",
                  "display_name": "시로코",
                  "group": "시로코"
                },
                {
                  "id": "tester",
                  "display_name": "시험 학생",
                  "group": null
                }
              ],
              "screen_checkable": [
                "id_shape",
                "id_machine_form",
                "id_taken",
                "id_alias",
                "id_blocked",
                "id_costume_only",
                "id_batch_duplicate",
                "name_shape",
                "name_taken"
              ]
            },
            "approval": {
              "candidate_id": "cand.student.10001",
              "character_id": 10001,
              "state": "approved",
              "student_id": "serika_new_year",
              "display_name": "세리카(새해)",
              "group": "세리카",
              "variant": "새해",
              "has_favorite_item": "no",
              "reason": null,
              "recorded_at": "2026-12-06T03:04:05Z",
              "subject_valid": true,
              "phase": "installed",
              "kr_release": null
            },
            "phase": "installed",
            "can_approve": {
              "enabled": false,
              "disabled_reason": "설치된 학생은 바꾸지 않습니다."
            },
            "can_hold": {
              "enabled": false,
              "disabled_reason": "설치된 학생은 바꾸지 않습니다."
            }
          },
          "unavailable_reasons": [
            "blocked_standalone_review_pending"
          ]
        }
      }
    },
    {
      "id": "approvals_get",
      "method": "metadata.manager.update.candidates.student.approvals.get",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.approvals.get",
        "params": {}
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "available",
          "snapshot_id": "4481c86dedce107c35e02434b9b0bbcf75b6e9dd531f770f26ce66ae7d6dcfd2",
          "state_revision": null,
          "data": {
            "to_version_id": "jp-1.74.0-5f0c1a2b",
            "approvals": [
              {
                "candidate_id": "cand.student.10003",
                "character_id": 10003,
                "state": "approved",
                "student_id": "shiroko_swimsuit",
                "display_name": "시로코(수영복)",
                "group": "시로코",
                "variant": "수영복",
                "has_favorite_item": "no",
                "reason": null,
                "recorded_at": "2026-12-06T03:04:05Z",
                "subject_valid": true,
                "phase": "candidate",
                "kr_release": null
              },
              {
                "candidate_id": "cand.student.20064",
                "character_id": 20064,
                "state": "held",
                "student_id": "tester_two",
                "display_name": "시험 학생 둘",
                "group": "시험 학생 둘",
                "variant": null,
                "has_favorite_item": null,
                "reason": "이름 확인 대기",
                "recorded_at": "2026-12-06T03:04:05Z",
                "subject_valid": true,
                "phase": "candidate",
                "kr_release": null
              },
              {
                "candidate_id": "cand.student.20063",
                "character_id": 20063,
                "state": "approved",
                "student_id": "kei",
                "display_name": "케이",
                "group": "케이",
                "variant": null,
                "has_favorite_item": "no",
                "reason": null,
                "recorded_at": "2026-12-06T03:04:05Z",
                "subject_valid": true,
                "phase": "awaiting_install",
                "kr_release": null
              },
              {
                "candidate_id": "cand.student.10001",
                "character_id": 10001,
                "state": "approved",
                "student_id": "serika_new_year",
                "display_name": "세리카(새해)",
                "group": "세리카",
                "variant": "새해",
                "has_favorite_item": "no",
                "reason": null,
                "recorded_at": "2026-12-06T03:04:05Z",
                "subject_valid": true,
                "phase": "installed",
                "kr_release": null
              },
              {
                "candidate_id": "cand.student.20065",
                "character_id": 20065,
                "state": "approved",
                "student_id": "old_id",
                "display_name": "옛 이름",
                "group": "옛 이름",
                "variant": null,
                "has_favorite_item": "no",
                "reason": null,
                "recorded_at": "2026-12-06T03:04:05Z",
                "subject_valid": false,
                "phase": "candidate",
                "kr_release": null
              }
            ],
            "counts": {
              "approved": 3,
              "held": 1,
              "invalid": 1,
              "awaiting_install": 1,
              "installed": 1
            }
          },
          "unavailable_reasons": []
        }
      }
    },
    {
      "id": "approve_written",
      "method": "metadata.manager.update.candidates.student.approve",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.approve",
        "params": {
          "candidate_id": "cand.student.10003",
          "student_id": "shiroko_swimsuit",
          "display_name": "시로코(수영복)",
          "group": "시로코",
          "variant": "수영복",
          "has_favorite_item": "no",
          "reason": null,
          "expected_snapshot_id": "c0ca42f8f6a5ad575369fec243e1e457a8dc4f98f6477e8b7365b5a7aff6eb08",
          "kr_release": null
        }
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "available",
          "snapshot_id": "13241f550f692b2f8a9595e81977398118090bbd6a4398c7905b75bd33559959",
          "previous_snapshot_id": "c0ca42f8f6a5ad575369fec243e1e457a8dc4f98f6477e8b7365b5a7aff6eb08",
          "state_revision": null,
          "data": {
            "receipt": {
              "capability": "student_additions_review",
              "revision": 7,
              "recorded_at": "2026-12-06T03:04:05Z",
              "storage": {
                "kind": "user_folder",
                "display": "developer-tools/metadata-manager/review-records.json"
              }
            },
            "view": {
              "candidate_id": "cand.student.10003",
              "character_id": 10003,
              "state": "approved",
              "student_id": "shiroko_swimsuit",
              "display_name": "시로코(수영복)",
              "group": "시로코",
              "variant": "수영복",
              "has_favorite_item": "no",
              "reason": null,
              "recorded_at": "2026-12-06T03:04:05Z",
              "subject_valid": true,
              "phase": "candidate",
              "kr_release": null
            },
            "notices": [
              "id_costume_hint"
            ]
          },
          "unavailable_reasons": []
        }
      }
    },
    {
      "id": "hold_written",
      "method": "metadata.manager.update.candidates.student.hold",
      "request": {
        "version": 1,
        "method": "metadata.manager.update.candidates.student.hold",
        "params": {
          "candidate_id": "cand.student.20063",
          "reason": "id를 다시 정함",
          "expected_snapshot_id": "c28985211bbf5befc80a9e167ba7fff4f46ac46d1e11888603bf21f2a4ee7f86"
        }
      },
      "response": {
        "version": 1,
        "ok": true,
        "result": {
          "schema_version": 1,
          "availability": "available",
          "snapshot_id": "0d8ed2268f49af7d5f915692fab0ff2de2a96101e17d65827512bf1dcc0f71c8",
          "previous_snapshot_id": "c28985211bbf5befc80a9e167ba7fff4f46ac46d1e11888603bf21f2a4ee7f86",
          "state_revision": null,
          "data": {
            "receipt": {
              "capability": "student_additions_review",
              "revision": 8,
              "recorded_at": "2026-12-06T03:04:05Z",
              "storage": {
                "kind": "user_folder",
                "display": "developer-tools/metadata-manager/review-records.json"
              }
            },
            "view": {
              "candidate_id": "cand.student.20063",
              "character_id": 20063,
              "state": "held",
              "student_id": "kei",
              "display_name": "케이",
              "group": "케이",
              "variant": null,
              "has_favorite_item": null,
              "reason": "id를 다시 정함",
              "recorded_at": "2026-12-06T03:04:05Z",
              "subject_valid": true,
              "phase": "awaiting_install",
              "kr_release": null
            },
            "notices": []
          },
          "unavailable_reasons": []
        }
      }
    }
  ]
}
''';
