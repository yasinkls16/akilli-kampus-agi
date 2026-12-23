ARG PYTHON_IMAGE=python:3.12.7-slim-bookworm
FROM ${PYTHON_IMAGE}
WORKDIR /app
COPY server.py .
USER nobody
CMD ["python", "-u", "server.py"]
