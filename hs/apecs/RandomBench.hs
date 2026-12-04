{-# LANGUAGE DataKinds #-}
{-# LANGUAGE FlexibleInstances #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE ScopedTypeVariables #-}
{-# LANGUAGE TemplateHaskell #-}
{-# LANGUAGE TypeFamilies #-}

-- | The @random-access@ scenario for apecs 0.10.1, on the default 'Map'
-- store. See @SparseBench.hs@ for why the uncached store is the one measured.
--
-- The shuffled order and the entity-id table are identical to the olmecs and
-- Rust drivers, so all three read the same ids in the same order.
module Main (main) where

import Apecs
import Control.Monad (forM_, replicateM, replicateM_)
import qualified Data.Time.Clock as Clock
import Data.Time.Clock.POSIX (utcTimeToPOSIXSeconds)
import qualified Data.Vector.Unboxed.Mutable as UM
import Text.Printf (printf)

newtype Scalar = Scalar Float deriving (Show)
instance Component Scalar where type Storage Scalar = Map Scalar

makeWorld "World" [''Scalar]

nEntity, reps, nRuns :: Int
nEntity = 100000
reps = 20
nRuns = 5

timeIt :: IO () -> IO Double
timeIt act = do
  t0 <- Clock.getCurrentTime
  replicateM_ reps act
  t1 <- Clock.getCurrentTime
  pure $ realToFrac (utcTimeToPOSIXSeconds t1 - utcTimeToPOSIXSeconds t0)
       * 1e9 / fromIntegral reps / fromIntegral nEntity

shuffle :: Int -> IO (UM.IOVector Int)
shuffle n = do
  v <- UM.generate n id
  let go !i !state
        | i <= 0 = pure ()
        | otherwise = do
            let state' = state * 6364136223846793005 + 1442695040888963407
                j = fromIntegral ((state' `div` 2097152) `mod` fromIntegral (i + 1))
            a <- UM.unsafeRead v i
            b <- UM.unsafeRead v j
            UM.unsafeWrite v i b
            UM.unsafeWrite v j a
            go (i - 1) state'
  go (n - 1) (0x5EED :: Int)
  pure v

main :: IO ()
main = do
  w <- initWorld
  eids <- UM.new nEntity
  runSystem
    ( forM_ [0 .. nEntity - 1] $ \i -> do
        e <- newEntity (Scalar (fromIntegral i))
        let Entity eid = e
        set e (Scalar (fromIntegral eid))
        liftIO (UM.unsafeWrite eids i eid)
    )
    w
  order <- shuffle nEntity
  printf "entities: %d, deterministic shuffle, %d reps\n" nEntity reps

  let lookupAll = do
        let go !i !acc
              | i >= nEntity = pure acc
              | otherwise = do
                  j <- UM.unsafeRead order i
                  eid <- UM.unsafeRead eids j
                  Scalar v <- runSystem (get (Entity eid)) w
                  go (i + 1) (acc + realToFrac v)
        go 0 (0 :: Double)
  ck <- lookupAll
  printf "  checksum %.0f (expect %.0f)\n" (ck :: Double)
         (fromIntegral (nEntity * (nEntity - 1) `div` 2) :: Double)
  ts <- replicateM nRuns (timeIt (lookupAll >> pure ()))
  printf "  getC via runSystem  %6.3f ns/lookup\n" (minimum ts :: Double)
