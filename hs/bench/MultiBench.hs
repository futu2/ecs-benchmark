{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @multi-query@ scenario on the game-facing API.
--
-- A game does not run one query; it runs a handful of systems, each with its
-- own query, every frame. Four queries over four two-float components:
--
-- > Qa = Qb + 1 ; Qb = Qc + 1 ; Qc = Qd + 1 ; Qd = Qa + 1
--
-- Each query visits all 10000 entities, so the report divides by 4 * 10000.
-- The point is the per-query setup cost, which is invisible when the table only
-- has a single query.
module Main (main) where

import Control.Monad (forM_, replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Qa = Qa !Float !Float deriving (Eq, Show, Generic)
data Qb = Qb !Float !Float deriving (Eq, Show, Generic)
data Qc = Qc !Float !Float deriving (Eq, Show, Generic)
data Qd = Qd !Float !Float deriving (Eq, Show, Generic)

type World = DW.World '[Qa, Qb, Qc, Qd]

worldSize, reps, nRuns :: Int
worldSize = 10000
reps = 500
nRuns = 8

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral visited

mkWorld :: IO World
mkWorld = do
  w <- DW.newWorld @World (worldSize * 2) worldSize
  forM_ [0 .. worldSize - 1] $ \_ ->
    DW.runSystem (DW.spawn (Qa 0 0, Qb 1 0.5, Qc 2 0.25, Qd 3 0.125)) w
  pure w

main :: IO ()
main = do
  w <- mkWorld
  let step = DW.runSystem
        ( do
            DW.cmap (\(Qb bx by, Qa _ _) -> Qa (bx + 1) (by + 0.5))
            DW.cmap (\(Qc cx cy, Qb _ _) -> Qb (cx + 1) (cy + 0.5))
            DW.cmap (\(Qd dx dy, Qc _ _) -> Qc (dx + 1) (dy + 0.5))
            DW.cmap (\(Qa ax ay, Qd _ _) -> Qd (ax + 1) (ay + 0.5))
        )
        w
  step
  ck <- DW.runSystem
          ( do
              a <- DW.cfold (\acc (Qa x _) -> acc + realToFrac x) (0 :: Double)
              b <- DW.cfold (\acc (Qb x _) -> acc + realToFrac x) a
              c <- DW.cfold (\acc (Qc x _) -> acc + realToFrac x) b
              DW.cfold (\acc (Qd x _) -> acc + realToFrac x) c
          )
          w
  ts <- replicateM nRuns (timeIt (4 * worldSize) step)
  printf "  multi-query %6.3f ns/visited  (visits=%d, checksum=%.0f)\n"
    (minimum ts :: Double) (4 * worldSize) ck
  putStrLn "  reference (RESULTS.md, hecs 0.11): multi-query 0.541"
