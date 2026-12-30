import sys

if __name__ == "__main__":
    try:
        from neuro_sim.app import main
    except ImportError as error:
        print(f"NeuroSim: {error}. Use the bundled Linux build or install build-requirements.txt.",
              file=sys.stderr, flush=True)
        raise SystemExit(2)
    raise SystemExit(main())
