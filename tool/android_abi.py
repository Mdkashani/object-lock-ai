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

    # Insert at the start of the closing-brace line. Inserting immediately
    # before the brace leaves its indentation in front of the new block and
    # produces malformed Gradle formatting.
    line_start = source.rfind("\\n", 0, closing_brace) + 1
    closing_indent = source[line_start:closing_brace]
    if closing_indent.strip():
        raise ValueError("defaultConfig closing brace must be on its own line")
    child_indent = closing_indent + "    "
    nested_indent = child_indent + "    "

    if kotlin_dsl:
        block = (
            f'{child_indent}ndk {{\\n'
            f'{nested_indent}abiFilters += listOf("arm64-v8a")\\n'
            f"{child_indent}}}\\n"
        )
    else:
        block = (
            f"{child_indent}ndk {{\\n"
            f'{nested_indent}abiFilters "arm64-v8a"\\n'
            f"{child_indent}}}\\n"
        )
    return source[:line_start] + block + source[line_start:]
