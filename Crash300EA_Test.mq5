//+------------------------------------------------------------------+
//|                                             Crash300EA_Test.mq5  |
//|  Strategy-Tester optimisation harness for Crash300EA.            |
//|                                                                  |
//|  Attach to the "Crash 300 Index" M1 chart inside the Strategy    |
//|  Tester. All inputs mirror Crash300EA.mq5. Run with "Every tick" |
//|  model and variable spread.                                      |
//|                                                                  |
//|  Optimisation order (see requirements Section 14.3):             |
//|    1) SPIKE_THRESHOLD   [1.5 .. 3.0  step 0.25]                  |
//|    2) CLUSTER_GAP       [1 .. 5      step 1]                     |
//|    3) SL_DISTANCE_POINTS[2500 .. 5000 step 250]                  |
//|    4) TP_DISTANCE_POINTS[8000 .. 25000 step 1000]                |
//|    5) MAX_HOLD_BARS     [8 .. 20     step 1]                     |
//|    6) KELLY_FRACTION    [0.10 .. 0.40 step 0.05]                 |
//|                                                                  |
//|  Use walk-forward: optimise on first 60% of the data range,      |
//|  validate on last 40%. Reject curve-fits (huge train, weak test).|
//+------------------------------------------------------------------+

// This file is a thin wrapper that pulls in the main EA so that the
// MetaTrader Strategy Tester can load an EA with its own filename
// (some workflow preferences pin testers to a dedicated file).
#include "Crash300EA.mq5"
