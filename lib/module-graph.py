#!/usr/bin/env python3
"""Render relationships from module.sh's validated manifest values."""
import argparse
import sys


def words(value):
    return value.split()


def path_overlaps(left, right):
    left = left.rstrip("/")
    right = right.rstrip("/")
    return left == right or left.startswith(right + "/") or right.startswith(left + "/")


def cycle_key(cycle):
    nodes = cycle[:-1]
    rotations = [nodes[index:] + nodes[:index] for index in range(len(nodes))]
    best = min(rotations)
    return tuple(best + [best[0]])


def find_cycles(graph):
    state = {module: 0 for module in graph}
    stack = []
    found = set()

    def visit(module):
        state[module] = 1
        stack.append(module)
        for required in graph[module]:
            if required not in graph:
                continue
            if state[required] == 0:
                visit(required)
            elif state[required] == 1:
                found.add(cycle_key(stack[stack.index(required):] + [required]))
        stack.pop()
        state[module] = 2

    for module in graph:
        if state[module] == 0:
            visit(module)
    return sorted(found)


def closure(module, graph):
    result = []
    seen = set()
    pending = list(graph[module])
    while pending:
        current = pending.pop(0)
        if current in seen or current not in graph:
            continue
        seen.add(current)
        result.append(current)
        pending.extend(graph[current])
    return result


def display(values):
    return " ".join(values) if values else "-"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plain", action="store_true", help="write stable tab-separated records")
    parser.add_argument("ids", nargs="*", help="show selected module IDs; default: all modules")
    args = parser.parse_args()

    modules = {}
    for line_number, line in enumerate(sys.stdin, 1):
        if not line.strip():
            continue
        fields = line.rstrip("\n").split("\t")
        if len(fields) != 6 or not fields[0]:
            print("module graph: invalid manifest data on input line {}".format(line_number), file=sys.stderr)
            return 2
        module, requires, data, config, shared, shared_with = fields
        modules[module] = {
            "requires": words(requires),
            "data": words(data),
            "config": words(config),
            "shared": words(shared),
            "shared_with": words(shared_with),
        }

    errors = []
    for module, facts in modules.items():
        for reference in facts["requires"]:
            if reference not in modules:
                errors.append('modules/{}: REQUIRES references missing module "{}"'.format(module, reference))
        for reference in facts["shared_with"]:
            if reference not in modules:
                errors.append('modules/{}: SHARED_WITH references missing module "{}"'.format(module, reference))
            elif reference == module:
                errors.append("modules/{}: SHARED_WITH cannot name itself".format(module))
    for cycle in find_cycles({module: facts["requires"] for module, facts in modules.items()}):
        errors.append("module dependency cycle: {}".format(" -> ".join(cycle)))

    if args.ids:
        for module in args.ids:
            if module not in modules:
                errors.append('no module called "{}"'.format(module))
    if errors:
        for error in sorted(set(errors)):
            print("module graph: " + error, file=sys.stderr)
        return 1

    selected = args.ids or list(modules)
    closures = {module: closure(module, {key: facts["requires"] for key, facts in modules.items()}) for module in modules}
    direct_reverse = {
        module: [candidate for candidate, facts in modules.items() if module in facts["requires"]]
        for module in modules
    }
    all_reverse = {
        module: [candidate for candidate in modules if module in closures[candidate]]
        for module in modules
    }

    overlaps = []
    for index, left_module in enumerate(modules):
        left = modules[left_module]
        left_paths = [(kind, path) for kind in ("data", "config", "shared") for path in left[kind]]
        for right_module in list(modules)[index + 1:]:
            right = modules[right_module]
            right_paths = [(kind, path) for kind in ("data", "config", "shared") for path in right[kind]]
            for left_kind, left_path in left_paths:
                for right_kind, right_path in right_paths:
                    if path_overlaps(left_path, right_path):
                        overlaps.append((left_module, left_kind, left_path, right_module, right_kind, right_path))

    if args.plain:
        print("module\tid\tdirect_dependencies\ttransitive_dependencies\treverse_direct\treverse_transitive\tdata_paths\tconfig_paths\tshared_paths\tshared_with")
        for module in selected:
            facts = modules[module]
            fields = (
                "module", module, display(facts["requires"]), display(closures[module]),
                display(direct_reverse[module]), display(all_reverse[module]),
                display(facts["data"]), display(facts["config"]), display(facts["shared"]),
                display(facts["shared_with"]),
            )
            print("\t".join(fields))
        print("shared-path\tmodule_a\tkind_a\tpath_a\tmodule_b\tkind_b\tpath_b")
        for overlap in overlaps:
            if overlap[0] in selected or overlap[3] in selected:
                print("\t".join(("shared-path",) + overlap))
        return 0

    for module in selected:
        facts = modules[module]
        print("Module: {}".format(module))
        print("  Direct dependencies: {}".format(display(facts["requires"])))
        print("  Transitive dependencies (direct and indirect): {}".format(display(closures[module])))
        print("  Direct reverse dependencies: {}".format(display(direct_reverse[module])))
        print("  Transitive reverse dependencies (direct and indirect): {}".format(display(all_reverse[module])))
        print("  Data paths: {}".format(display(facts["data"])))
        print("  Configuration paths: {}".format(display(facts["config"])))
        print("  Borrowed/shared paths: {}".format(display(facts["shared"])))
        print("  Declared shared with: {}".format(display(facts["shared_with"])))
    matching = [overlap for overlap in overlaps if overlap[0] in selected or overlap[3] in selected]
    print("Shared resource path overlaps:")
    if not matching:
        print("  none")
    for left_module, left_kind, left_path, right_module, right_kind, right_path in matching:
        print("  {} {} {} <-> {} {} {}".format(left_module, left_kind, left_path, right_module, right_kind, right_path))
    return 0


if __name__ == "__main__":
    sys.exit(main())
