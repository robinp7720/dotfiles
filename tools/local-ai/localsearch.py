"""Use the system TinySPARQL bindings to read LocalSearch's extracted text."""
import hashlib
import json
from pathlib import Path

import gi
gi.require_version("Tsparql", "3.0")
from gi.repository import Gio, Tsparql

connection = Tsparql.SparqlConnection.bus_new("org.freedesktop.LocalSearch3", None, None)
cursor = connection.query("""
    SELECT ?url ?text WHERE {
        ?doc nie:isStoredAs ?file ; nie:plainTextContent ?text .
        ?file nie:url ?url .
        FILTER (STRSTARTS(?url, "file:///"))
    }
""", None)

while cursor.next(None):
    path = Gio.File.new_for_uri(cursor.get_string(0)[0]).get_path()
    text = cursor.get_string(1)[0].strip()
    if path and text and Path(path).is_file():
        print(json.dumps([path, hashlib.sha256(text.encode()).hexdigest(), text]))
