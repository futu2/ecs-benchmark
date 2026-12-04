{-# LANGUAGE DataKinds #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}
{-# LANGUAGE TypeFamilies #-}

-- | The full stack: a multi-archetype world, a compiled query, and a transform
-- per archetype.
--
-- This is the shape the Rust side measures for hecs' @many-archetypes@ scenario:
-- 8000 entities over 8 component-set combinations, a query touching one
-- component present in all of them.
--
-- Both paths go through 'cmapV', which pairs by entity here -- the archetype
-- arrays do not share a dense order, so nothing vectorises and the two columns
-- come out within ~1.0x of each other. That is the finding, not a failure.
-- An earlier version compared against a scalar @cmap@ and claimed 8.5x; that
-- function assumed dense index @i@ meant the same entity on both sides, which
-- a sparse set does not guarantee, so it was removed.
--
-- Compare with results/RESULTS.md: hecs 0.264 ns/visited on the same workload,
-- shipyard 1.169, bevy 2.349. This column is the entity-paired path, not the
-- aligned one, so it is not directly comparable; for the aligned path see the
-- many-archetypes benchmark.

module Main (main) where

import Control.Monad (replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Generics
import Text.Printf (printf)
import System.Environment (getArgs)

import Dynamecs.Component
import Dynamecs.Lane (laneAdd)
import Dynamecs.BroadPhase
import Dynamecs.World

data Position = Position !Float !Float deriving (Generic)
data Velocity = Velocity !Float !Float deriving (Generic)

nEntity, nArch, reps, nRuns :: Int
nEntity = 8000
nArch = 8
reps = 200
nRuns = 5

timeIt :: Int -> IO () -> IO Double
timeIt visited act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral visited

main :: IO ()
main = do
  as <- getArgs
  let useAdd = case as of ("add":_) -> True; _ -> False
  w <- newArchWorld :: IO (ArchWorld (Store Position, Store Velocity))
  posId <- componentId w
  velId <- componentId w
  tagId <- componentId w
  let per = nEntity `div` nArch

  -- eight archetypes, each with its own component set; every one has Position
  archs <- mapM (\i -> do
    p <- newStore @Position per
    v <- newStore @Velocity per
    fillStore v (fromIntegral (i + 1))
    let m = case i `mod` 4 of
              0 -> maskOf [posId]
              1 -> maskOf [posId, velId]
              2 -> maskOf [posId, tagId]
              _ -> maskOf [posId, velId, tagId]
    addArchetypeTo w m per (p, v)
    pure (p, v)) [0 .. nArch - 1]

  -- hecs' many-archetypes queries Pos alone, which every archetype has.
  -- Matching on {pos, vel} would visit only half the entities and the
  -- denominator would be wrong.
  q <- compileQuery w (maskOf [posId])
  printf "entities %d over %d archetypes, query matches %d\n"
    nEntity nArch (querySize q)

  -- Both paths go through 'cmapV', so the entity-pairing cost is identical in
  -- the two columns and cancels out; the only difference is whether the
  -- operator has a vector instruction. The old scalar path was a separate
  -- @cmap@ taking a component function, but that assumed dense index i meant
  -- the same entity on both sides -- which a sparse set does not guarantee --
  -- so it was removed rather than left as a trap.
  let stepJoin = runQuery q $ \(p, v) -> cmapV laneAdd p v
      stepScalar = runQuery q $ \(p, v) -> cmapV (laneOther (+)) p v
  stepJoin
  tAdd <- minimum <$> replicateM nRuns (timeIt nEntity stepJoin)
  printf "  cmapV laneAdd   %6.3f ns/visited\n" (tAdd :: Double)

  stepScalar
  tScalar <- minimum <$> replicateM nRuns (timeIt nEntity stepScalar)
  printf "  cmapV laneOther %6.3f ns/visited\n" (tScalar :: Double)

  -- verify
  let (p0, _) = case archs of
                   (x : _) -> x
                   [] -> error "no archetypes"
  x <- readStore p0 0 0
  printf "  checksum: pos[0] = %.1f\n" (x :: Float)
  putStrLn "  reference (same workload, results/RESULTS.md):"
  putStrLn "    hecs 0.264   shipyard 1.169   bevy 2.349   specs 12.60"
