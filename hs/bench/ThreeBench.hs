{-# LANGUAGE BangPatterns #-}
{-# LANGUAGE DataKinds #-}
{-# LANGUAGE DeriveGeneric #-}
{-# LANGUAGE TypeApplications #-}

-- | The @three-components@ scenario on the game-facing API.
--
-- 10000 entities; the first 1000 carry @Velocity@ and @Health@, the rest only
-- @Position@. The update is the smallest join that is not the two-component
-- @pos += vel@: three reads, one write, and a second term in the y update.
--
-- The point of the row is to keep every framework honest about generic query
-- machinery. A two-component join is special-cased in most engines (including
-- olmecs: its fused loop is a dedicated instance); a three-component query
-- goes through the group layer, where a per-row store lookup or an uncached
-- alignment scan shows up immediately.
module Main (main) where

import Control.Monad (forM_, replicateM, replicateM_, when)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Generics (Generic)
import Text.Printf (printf)

import qualified Olmecs as DW

data Position = Position !Float !Float deriving (Eq, Show, Generic)
data Velocity = Velocity !Float !Float deriving (Eq, Show, Generic)
data Health = Health !Float deriving (Eq, Show, Generic)

type World = DW.World '[Position, Velocity, Health]

worldSize, hits, reps, nRuns :: Int
worldSize = 10000
hits = worldSize `div` 10
reps = 2000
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
  forM_ [0 .. worldSize - 1] $ \i -> do
    e <- DW.runSystem (DW.spawn (Position 0 0)) w
    when (i < hits) $ do
      DW.runSystem (DW.insertC e (Velocity 1 0.5)) w
      DW.runSystem (DW.insertC e (Health 1.0)) w
  pure w

main :: IO ()
main = do
  w <- mkWorld
  let step = DW.runSystem
               (DW.cmap (\(Velocity vx vy, Position px py, Health h) ->
                           Position (px + vx) (py + vy + h * 0.5))) w
  step
  ck <- DW.runSystem (DW.cfold (\acc (Position x _) -> acc + realToFrac x) (0 :: Double)) w
  ts <- replicateM nRuns (timeIt hits step)
  printf "  three-components %6.3f ns/visited  (hits=%d, checksum=%.0f)\n"
    (minimum ts :: Double) hits ck
  putStrLn "  reference (RESULTS.md, hecs 0.11): three-components 0.764"
