def _matching_brace(source: str, opening_brace: int) -> int:
    depth = 0
    for index in range(opening_brace, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return index
    raise ValueError("Unbalanced Gradle braces")


def add_arm64_abi_filter(source: str, *, kotlin_dsl: bool) -> str:
    """Restrict the Android app module to ARM64 native libraries."""
    marker = 'abiFilters += listOf("arm64-v8a")' if kotlin_dsl else 'abiFilters "arm64-v8a"'
    if marker in source:
        return source

    config_start = source.find("defaultConfig")
    if config_start < 0:
        raise ValueError("Could not find defaultConfig block in Android Gradle file")
    opening_brace = source.find("{", config_start)
    if opening_brace < 0:
        raise ValueError("Could not find defaultConfig opening brace")
    closing_brace = _matching_brace(source, opening_brace)

    indent_match = source[opening_brace + 1:closing_brace]
    lines = indent_match.splitlines()
    child_indent = "        "
    for line in lines:
        stripped = line.lstrip()
        if stripped and not stripped.startswith("//"):
            child_indent = line[:len(line) - len(stripped)]
            break
    nested_indent = child_indent + "    "

    if kotlin_dsl:
        block = (
            f"\n{child_indent}ndk {{\n"
            f'{nested_indent}abiFilters += listOf("arm64-v8a")\n'
            f"{child_indent}}}\n"
        )
    else:
        block = (
            f"\n{child_indent}ndk {{\n"
            f'{nested_indent}abiFilters "arm64-v8a"\n'
            f"{child_indent}}}\n"
        )
    return source[:closing_brace] + block + source[closing_brace:]
