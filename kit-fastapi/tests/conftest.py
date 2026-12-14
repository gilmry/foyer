"""Profil Hypothesis du kit, déclaré une fois : déterministe (mêmes exemples en local et en CI),
sans base d'exemples sur disque, nombre d'exemples fixé, pas d'échéance par exemple (machine
partagée). `KIT_HYPOTHESIS_EXEMPLES` l'élargit pour une campagne ponctuelle."""
from __future__ import annotations

import os

from hypothesis import HealthCheck, settings

settings.register_profile(
    "kit",
    derandomize=True,
    database=None,
    deadline=None,
    max_examples=int(os.environ.get("KIT_HYPOTHESIS_EXEMPLES", "100")),
    suppress_health_check=[HealthCheck.too_slow],
    print_blob=False,
)
settings.load_profile("kit")
