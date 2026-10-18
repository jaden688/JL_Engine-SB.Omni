from __future__ import annotations

import json
from pathlib import Path

from julian_metamorph.quarry import QuarryStore


def test_genome_constructor_ingest_count_and_search(tmp_path: Path) -> None:
    genome = tmp_path / "genome"
    genome.mkdir()
    (genome / "models.jsonl").write_text(
        "\n".join(
            [
                json.dumps(
                    {
                        "id": "owner/tiny-code",
                        "pipeline_tag": "text-generation",
                        "library_name": "transformers",
                        "downloads": 12,
                        "likes": 3,
                        "license": "apache-2.0",
                        "jm_metadata": {"role": "coding", "capability": "Julia code"},
                    }
                ),
                "{malformed",
            ]
        ),
        encoding="utf-8",
    )
    store = QuarryStore(tmp_path / "quarry.db", genome_dir=genome)

    receipt = store.ingest_genome()
    assert receipt == {"files": 1, "ingested": 1, "skipped": 1}
    assert store.hf_count() == 1
    hits = store.search_hf("Julia code", limit=5)
    assert len(hits) == 1
    assert hits[0]["id"] == "owner/tiny-code"
    assert hits[0]["jm_metadata"]["capability"] == "Julia code"


def test_genome_methods_are_empty_without_configured_directory(tmp_path: Path) -> None:
    store = QuarryStore(tmp_path / "quarry.db")
    assert store.genome_dir is None
    assert store.ingest_genome() == {"files": 0, "ingested": 0, "skipped": 0}
    assert store.search_hf("anything") == []
