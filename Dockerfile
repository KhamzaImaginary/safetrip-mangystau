# Judged CLI image. Runs with: docker run --network none --cpus 4 --memory 8g ...
# The core is standard-library Python, so nothing is downloaded at run time.
FROM python:3.11-slim

WORKDIR /app
COPY core/ /app/core/
COPY schemas/ /app/schemas/
COPY data/ /app/data/

# --no-build-isolation: build with the image's own setuptools, no extra downloads.
RUN pip install --no-cache-dir --no-build-isolation /app/core

ENV SAFETRIP_DATA=/app/data \
    SAFETRIP_SCHEMAS=/app/schemas \
    PYTHONDONTWRITEBYTECODE=1

WORKDIR /work
ENTRYPOINT ["safetrip"]
CMD ["--help"]
