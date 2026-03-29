import os
import redis
from flask import Flask, jsonify, request

app = Flask(__name__)

# Redis configuration from environment variables (set via ConfigMap/Secret)
REDIS_HOST = os.environ.get("REDIS_HOST", "localhost")
REDIS_PORT = int(os.environ.get("REDIS_PORT", 6379))
REDIS_PASSWORD = os.environ.get("REDIS_PASSWORD", "")

r = redis.Redis(host=REDIS_HOST, port=REDIS_PORT, password=REDIS_PASSWORD or None,
                decode_responses=True)


@app.route("/")
def index():
    return jsonify({"message": "Welcome to the CRUD app", "status": "running"})


@app.route("/health")
def health():
    try:
        r.ping()
        return jsonify({"status": "healthy", "redis": "connected"}), 200
    except redis.ConnectionError:
        return jsonify({"status": "unhealthy", "redis": "disconnected"}), 503


@app.route("/items", methods=["GET"])
def get_items():
    keys = r.keys("item:*")
    items = {}
    for key in keys:
        items[key] = r.get(key)
    return jsonify(items)


@app.route("/items/<item_id>", methods=["GET"])
def get_item(item_id):
    value = r.get(f"item:{item_id}")
    if value is None:
        return jsonify({"error": "not found"}), 404
    return jsonify({"id": item_id, "value": value})


@app.route("/items/<item_id>", methods=["PUT"])
def create_or_update_item(item_id):
    data = request.get_json()
    if not data or "value" not in data:
        return jsonify({"error": "missing 'value' field"}), 400
    r.set(f"item:{item_id}", data["value"])
    return jsonify({"id": item_id, "value": data["value"]}), 200


@app.route("/items/<item_id>", methods=["DELETE"])
def delete_item(item_id):
    deleted = r.delete(f"item:{item_id}")
    if not deleted:
        return jsonify({"error": "not found"}), 404
    return jsonify({"deleted": item_id}), 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
