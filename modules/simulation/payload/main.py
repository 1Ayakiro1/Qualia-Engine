import sys

if __name__ == "__main__":
    try:
        from nerve_gears.app import main
    except ImportError as error:
        print(f"NerveGears: {error}. Use the bundled Linux build or install requirements.txt "
              "in this Python environment.", file=sys.stderr, flush=True)
        raise SystemExit(2)
    raise SystemExit(main())
