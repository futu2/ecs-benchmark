{-# LANGUAGE DataKinds #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TypeApplications #-}
{-# LANGUAGE TypeFamilies #-}

-- | What 'cmapV' costs on two stores, per operator.
--
-- 'cmapV' pairs elements by entity: the two dense arrays need not share an
-- order, so a lane is read and written through its own sparse-index lookup and
-- no operator can vectorise across it. The ratios across operators are
-- therefore expected to stay near 1.0x.
--
-- This used to compare against a separate scalar @cmap@ taking a component
-- function, with a "10x" claim in this comment. That function was removed: it
-- assumed dense index @i@ meant the same entity on both sides, which a sparse
-- set does not guarantee, so the comparison measured a wrong computation.
module Main (main) where


import Control.Monad (replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import GHC.Generics
import Text.Printf (printf)

import Dynamecs.Component

data Position = Position !Float !Float deriving (Generic)
data Velocity = Velocity !Float !Float deriving (Generic)

nEntity, reps, nRuns :: Int
nEntity = 10000
reps = 2000
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral (nEntity * 2)

report :: String -> IO () -> IO Double
report label act = do
  act
  t <- minimum <$> replicateM nRuns (timeIt act)
  printf "  %-30s %6.3f ns/float\n" label (t :: Double)
  pure t

main :: IO ()
main = do
  p <- newStore @Position nEntity
  v <- newStore @Velocity nEntity
  fillStore v 1.0
  fillStore p 2.0

  tAdd <- report "cmapV laneAdd" (cmapV laneAdd p v)
  tMul <- report "cmapV laneMul" (cmapV laneMul p v)
  tMax <- report "cmapV laneMax (no vector instr)" (cmapV laneMax p v)
  tS <- report "cmapV laneOther (+)" (cmapV (laneOther (+)) p v)

  printf "\n  add/scalar ratio: %.2fx\n" (tS / tAdd :: Double)
  printf "  max/add ratio:    %.2fx\n" (tMax / tAdd :: Double)
  printf "  (mul %.3f)\n" (tMul :: Double)
