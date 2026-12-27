# Single-player configuration

Use config.example.json as a template for the normal config.json. Defaults are in config.lua. Values must be positive whole numbers up to 1,000,000. Percentages are at most 100.

| Key | Default | Effect |
|---|---:|---|
| licenceMaxPoints | 20 | Ceiling |
| licenceStartingPoints | 20 | Defaults to the ceiling when omitted, cannot exceed it |
| licenceClaimDeduction | 1 | Assisted repair |
| licenceCleanRecoveryPoints | 1 | Award after clean distance |
| licenceCleanRecoveryKm | 100 | Kilometres per award |
| licenceDailyRecoveryPoints | 1 | Per elapsed day |
| licenceRestorationPercent | 50 | Share restored at zero, including Learners |
| licencePromotionPercent | 20 | Share added on promotion |

Dollar excess keys in order are excessL 500, excessC 1000, excessLC 2000, excessLR 4000, excessMR 7500, excessHR 15000, excessHC 30000, excessMC 50000 and excessRT 50000. The 50% base discount and cumulative 50% commercial cap remain gameplay rules. No premium or distance allowance applies.
