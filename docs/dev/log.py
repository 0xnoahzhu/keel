#!/usr/bin/env python3
"""Asks Keel's log: one order, one symbol, one run, one minute, what the person noted, and the last minutes decoded.

  python3 docs/dev/log.py <where> runs                         every run: when it began, how it ended, its faults
  python3 docs/dev/log.py <where> order 41                     the thread of an order; the number is Keel's, IBKR's or the permanent one
  python3 docs/dev/log.py <where> symbol NVDA
  python3 docs/dev/log.py <where> run 1a2b3c4d
  python3 docs/dev/log.py <where> minute 2026-12-23T10:31 [2]  that minute of New York, or two minutes from there
  python3 docs/dev/log.py <where> marks                        what was noted, and what was put aside
  python3 docs/dev/log.py <where> last [name] [words...]       the last minutes that were put aside (without a name the newest),
                                                               only messages with all of the words

<where> is Keel's folder, its folder logs, or the zip of Save and Export. --run <number> and --kind <a,b> narrow every question.
Nothing is changed and nothing is sent. docs/dev/LOG.md says what the lines mean.
"""
import json, re, struct, sys, zipfile, zlib
from datetime import datetime, timedelta
from pathlib import Path

MESSAGES = Path(__file__).resolve().parents[2] / "Sources" / "KeelWire" / "Messages"


class Place:
    """The files of a folder or of a zip."""

    def __init__(self, where):
        path = Path(where).expanduser()
        self.zip = zipfile.ZipFile(path) if path.suffix == ".zip" else None
        if self.zip:
            self.names = {n.split("/", 1)[-1]: n for n in self.zip.namelist() if not n.endswith("/") and "__MACOSX" not in n}
        else:
            root = path / "logs" if (path / "logs").is_dir() else path
            if not root.is_dir():
                sys.exit(f"log.py: there is no folder {root}")
            self.names = {str(f.relative_to(root)): f for f in root.rglob("*") if f.is_file()}

    def read(self, name):
        return self.zip.read(self.names[name]) if self.zip else self.names[name].read_bytes()

    def lines(self):
        for name in sorted(n for n in self.names if re.fullmatch(r"keel-\d{4}-\d\d-\d\d\.jsonl", n)):
            for line in self.read(name).split(b"\n"):
                try:
                    yield json.loads(line)
                except ValueError:
                    pass  # half a line, from an end by force

    def aside(self):
        return sorted({n.split("/")[1] for n in self.names if n.startswith("aside/") and n.count("/") > 1})


def values(value):
    if isinstance(value, dict):
        for inner in value.values():
            yield from values(inner)
    elif isinstance(value, list):
        for inner in value:
            yield from values(inner)
    else:
        yield value


def show(line):
    fields = json.dumps(line.get("fields", {}), ensure_ascii=False, separators=(",", ":"))
    print(f"{line['time'][:23]} {line['run']} #{line['n']:<6} {line['kind']:<8} {line['event']:<18} {fields}")


def thread(lines, number):
    """Every line about an order: the numbers that one line ties together lead to the others of the same run."""
    keys = ("order", "orderId", "permId", "id")
    known = {}
    # Twice: the permanent number comes later than the line that knows only Keel's own.
    for _ in range(2):
        for line in lines:
            mine = known.setdefault(line["run"], {("any", number)})
            fields = line.get("fields", {})
            inner = fields.get("order") if isinstance(fields.get("order"), dict) else {}
            pairs = {(k, str(d[k])) for d in (fields, inner) for k in keys if k in d and not isinstance(d[k], dict) and str(d[k]) not in ("0", "")}
            if any(p in mine or ("any", p[1]) in mine for p in pairs):
                mine |= pairs
                line["isOfOrder"] = True
    questions = {(l["run"], l["fields"]["question"]) for l in lines if l.get("isOfOrder") and "question" in l.get("fields", {})}
    return [l for l in lines if l.get("isOfOrder") or (l["run"], l.get("fields", {}).get("question")) in questions]


# The last minutes

class Names:
    """Names of messages and fields, read from Keel's own source: which field has which number stands there once."""

    def __init__(self):
        text = "\n".join(f.read_text() for f in sorted(MESSAGES.glob("*.swift")))
        self.fields, self.kinds = {}, {}
        parts = re.split(r"\n(?:public |package )?(?:indirect )?(?:struct|enum) (\w+)", text)
        for name, body in zip(parts[1::2], parts[2::2]):
            types = dict(re.findall(r"\bvar (\w+): \[?(\w+)", body)) | dict(re.findall(r"\blet (\w+): \[?(\w+)", body))
            for how, number, field in re.findall(r"write(\w+)\(fieldNumber: (\d+), (?:self\.)?(\w+)", body):
                self.fields.setdefault(name, {})[int(number)] = (field, types.get(field), how)
            lists = dict(re.findall(r"for (\w+) in (?:self\.)?(\w+)", body))
            for number, field in re.findall(r"writeNestedMessage\(fieldNumber: (\d+)[^)]*\) \{ (?:self\.)?(\w+)", body):
                field = lists.get(field, field)
                self.fields.setdefault(name, {})[int(number)] = (field, types.get(field), "NestedMessage")
        self.ids = {}
        for enum in ("IBIncomingMessageId", "IBOutgoingMessageId"):
            body = parts[parts.index(enum) + 1].split("\n}")[0]
            self.ids[enum] = {int(n): c for c, n in re.findall(r"case (\w+) = (\d+)", body)}
        self.bodies = {}
        for enum in ("IBEvent", "IBRequest"):
            body = parts[parts.index(enum) + 1].split("\n}")[0]
            self.bodies[enum] = {c.lower(): t for c, t in re.findall(r"case (\w+)\((\w+)\)", body)}

    OTHER = {"errmsg": "errormessage", "acctvalue": "accountvalue", "acctupdatetime": "accountupdatetime", "positiondata": "position", "newsbulletins": "newsbulletin",
             "executiondata": "executiondetails", "managedaccts": "managedaccounts", "acctdownloadend": "accountdataend",
             "securitydefinitionoptionparameter": "secdefoptparameter"}

    def message(self, is_in, number):
        name = self.ids["IBIncomingMessageId" if is_in else "IBOutgoingMessageId"].get(number, f"message {number}")
        low = name.lower()
        bodies = self.bodies["IBEvent" if is_in else "IBRequest"]
        return name, bodies.get(low) or bodies.get(self.OTHER.get(low, ""))


def varint(data, place):
    value = shift = 0
    while True:
        byte = data[place]
        value |= (byte & 0x7F) << shift
        place, shift = place + 1, shift + 7
        if byte < 0x80:
            return value, place


def protobuf(data, struct_name, names):
    known, result, place = names.fields.get(struct_name, {}), {}, 0
    while place < len(data):
        tag, place = varint(data, place)
        number, wire = tag >> 3, tag & 7
        field, kind, _ = known.get(number, (str(number), None, ""))
        if number == 0:
            raise ValueError("no field")
        if wire == 0:
            value, place = varint(data, place)
            value = value - (1 << 64) if value >= 1 << 63 else value
        elif wire == 1:
            value, place = struct.unpack_from("<d", data, place)[0], place + 8
        elif wire == 5:
            value, place = struct.unpack_from("<f", data, place)[0], place + 4
        elif wire == 2:
            length, place = varint(data, place)
            part, place = data[place:place + length], place + length
            if len(part) < length:
                raise ValueError("cut off")
            if kind in names.fields:
                value = protobuf(part, kind, names)
            else:
                try:
                    value = part.decode()
                    if not value.isprintable():
                        raise ValueError
                except ValueError:
                    try:
                        value = protobuf(part, None, names)
                    except (ValueError, IndexError, struct.error):
                        value = "0x" + part.hex()
        else:
            raise ValueError(f"wire type {wire}")
        if field in result:
            result[field] = (result[field] if isinstance(result[field], list) else [result[field]]) + [value]
        else:
            result[field] = value
    return result


def message(payload, direction, version, names):
    if payload[:4] == b"API\0":
        return "handshake", repr(payload[4:])
    is_in = direction == 1
    # From server version 201 on, the number of the message is four bytes; above 200 it says that protobuf follows.
    if version >= 201 and len(payload) >= 4:
        number, body = struct.unpack(">i", payload[:4])[0], payload[4:]
    else:
        head, _, body = payload.partition(b"\0")
        if not head.isdigit() or version == 0:
            return "handshake", " | ".join(p.decode(errors="replace") for p in payload.split(b"\0"))
        number = int(head)
    if number > 200:
        name, struct_name = names.message(is_in, number - 200)
        return name, json.dumps(protobuf(body, struct_name, names), ensure_ascii=False)
    name, _ = names.message(is_in, number)
    return name, " | ".join(p.decode(errors="replace") for p in body.split(b"\0")[:-1])


def records(data, at):
    while at + 18 <= len(data):
        length, micro, direction, form, connection, version = struct.unpack_from("<IqBBHH", data, at)
        payload, at = data[at + 18:at + 4 + length], at + 4 + length
        if at > len(data):
            return  # half a message, from an end by force
        if form == 2:  # several messages, packed: the length of the whole, then raw DEFLATE
            yield from records(zlib.decompress(payload[4:], -15), 0)
        else:
            yield micro, direction, form, connection, version, payload


def last(place, name, words):
    aside = [n for n in place.aside() if not name or name in n]
    if not aside:
        sys.exit("log.py: nothing was put aside" + (f" with {name}" if name else ""))
    name, names = aside[-1], Names()
    print(f"# {name}")
    for file in sorted(n for n in place.names if n.startswith(f"aside/{name}/")):
        if file.endswith("why.json"):
            print("# " + place.read(file).decode())
        if not file.endswith(".bin"):
            continue
        for micro, direction, form, connection, version, payload in records(place.read(file), 8):
            if form == 1:
                parsed = json.loads(payload)
                title, text = parsed["name"], json.dumps(parsed["fields"], ensure_ascii=False)
            else:
                try:
                    title, text = message(payload, direction, version, names)
                except (ValueError, IndexError, struct.error) as error:
                    title, text = "unreadable", f"{error}: 0x{payload[:64].hex()}"
            line = f"{new_york(micro)} {' <>*'[direction]} {connection} {title:<20} {text}"
            if all(w in line for w in words):
                print(line)


def new_york(micro):
    try:
        from zoneinfo import ZoneInfo
        zone = ZoneInfo("America/New_York")
    except Exception:
        zone = None
    return datetime.fromtimestamp(micro / 1e6, zone).strftime("%Y-%m-%dT%H:%M:%S.%f")


def main(arguments):
    def option(name):
        if name not in arguments:
            return None
        at = arguments.index(name)
        value = arguments[at + 1]
        del arguments[at:at + 2]
        return value

    only_run, kinds = option("--run"), option("--kind")
    if len(arguments) < 2:
        sys.exit(__doc__)
    place, what, rest = Place(arguments[0]), arguments[1], arguments[2:]
    if what == "last":
        return last(place, rest[0] if rest else None, rest[1:])
    lines = [l for l in place.lines() if not only_run or l["run"] == only_run]
    if what == "runs":
        runs = {}
        for line in lines:
            runs.setdefault(line["run"], []).append(line)
        for run, its in runs.items():
            end = next((l["fields"].get("why") for l in its if l["kind"] == "log" and l["event"] == "end"), "no end")
            print(f"{run}  {its[0]['time'][:19]} to {its[-1]['time'][:19]}  {len(its)} lines, {sum(l['kind'] == 'fault' for l in its)} faults, "
                  f"{sum(l['kind'] == 'mark' for l in its)} noted, ended: {end}")
        return None
    if what == "marks":
        found = [l for l in lines if l["kind"] == "mark" or l["event"] == "put-aside"]
    elif what == "order" and rest:
        found = thread(lines, rest[0])
    elif what == "symbol" and rest:
        found = [l for l in lines if rest[0] in list(values(l.get("fields", {})))]
    elif what == "run" and rest:
        found = [l for l in lines if l["run"] == rest[0]]
    elif what == "minute" and rest:
        start = datetime.fromisoformat(rest[0])
        end = start + timedelta(minutes=int(rest[1]) if len(rest) > 1 else 1)
        found = [l for l in lines if start.isoformat() <= l["time"][:19] < end.isoformat()]
    else:
        sys.exit(__doc__)
    for line in found:
        if not kinds or line["kind"] in kinds.split(","):
            show(line)
    return None


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except BrokenPipeError:
        pass
