# d2relay in a container (Fly.io builds this remotely: no local Docker needed). Standard library only.
FROM python:3.13-slim
COPY d2relay.py /app/d2relay.py
USER nobody
EXPOSE 4000
# --proxy-protocol: behind Fly's proxy_proto handler (fly.toml), each connection starts with the player's own address
CMD ["python3", "-u", "/app/d2relay.py", "--port", "4000", "--proxy-protocol"]
