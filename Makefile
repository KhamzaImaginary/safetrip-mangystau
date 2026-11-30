PY      ?= python3
RUN     = PYTHONPATH=core $(PY) -m safetrip
BUILD   = build

.PHONY: test check assess ask serve build-db manifest sync-schemas docker-build docker-run mobile-test import-map

test:                      ## core test suite (T-001, Appendix A, assistant, SOS, server)
	cd core && $(PY) -m pytest -q

check:                     ## validate dataset + mitigation coverage for all 12 factors
	$(RUN) check

assess:                    ## brief CLI: assess the sample trips
	$(RUN) assess --trips data/trips_t001.jsonl --out $(BUILD)/assess.jsonl && cat $(BUILD)/assess.jsonl

ask:                       ## brief CLI: answer the sample questions
	$(RUN) ask --questions data/qa_t001.jsonl --out $(BUILD)/answers.jsonl && cat $(BUILD)/answers.jsonl

serve:                     ## local JSON API for the Flutter app
	$(RUN) serve --host 127.0.0.1 --port 8765

import-map:                ## OSM extract -> data_mangystau/ (make import-map PBF=kazakhstan-latest.osm.pbf)
	$(RUN) import-osm $(PBF) --out data_mangystau

build-db:                  ## SQLite database for the offline package
	$(RUN) build-db --out $(BUILD)/safetrip.db

manifest:                  ## package manifest with sizes and SHA-256
	$(RUN) manifest

sync-schemas:              ## copy the shared SQL schema into the Flutter assets
	cp schemas/sqlite/001_core.sql mobile/assets/schemas/001_core.sql

docker-build:
	docker build -t safetrip .

docker-run:                ## same limits as the jury: no network, 4 CPUs, 8 GB
	mkdir -p $(BUILD)
	docker run --rm --network none --cpus 4 --memory 8g -v "$(CURDIR)/$(BUILD):/work" safetrip \
		assess --trips /app/data/trips_t001.jsonl --out /work/assess.jsonl
	docker run --rm --network none --cpus 4 --memory 8g -v "$(CURDIR)/$(BUILD):/work" safetrip \
		ask --questions /app/data/qa_t001.jsonl --out /work/answers.jsonl

mobile-test:               ## Dart tests (needs the Flutter SDK)
	cd mobile && flutter test
