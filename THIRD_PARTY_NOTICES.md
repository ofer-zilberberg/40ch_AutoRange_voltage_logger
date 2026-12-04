# Third-party software

This program makes use of the following components. Each remains under its own license.
License texts are available at the links below, and the license files of the embedded Java
runtime are installed with the program in `java\legal`.

| Component | Author | License | Source |
|-----------|--------|---------|--------|
| Processing core library (`core-4.5.8.jar`) | Processing Foundation and contributors | GNU LGPL v2.1 | https://github.com/processing/processing4 |
| G4P (GUI for Processing, `G4P.jar`) | Peter Lager | GNU LGPL v2.1 or later | http://www.lagers.org.uk/g4p |
| grafica (`grafica.jar`) | Javier Graciá Carpio | GNU LGPL | https://github.com/jagracar/grafica |
| jSerialComm 2.11.4 | Fazecast, Inc. | Apache License 2.0 (also available under LGPL v3) | https://github.com/Fazecast/jSerialComm |
| JOGL and GlueGen 2.6.0 (shipped with Processing) | JogAmp community | BSD-style (2-clause) | https://jogamp.org |
| ANTLR 2.7.7 (shipped with Processing) | Terence Parr and contributors | BSD-style | https://www.antlr2.org |
| Kotlin standard library 2.3.21 (shipped with Processing) | JetBrains | Apache License 2.0 | https://kotlinlang.org |
| JetBrains annotations 13.0 (shipped with Processing) | JetBrains | Apache License 2.0 | https://github.com/JetBrains/java-annotations |
| OpenJDK runtime (embedded Java) | Oracle and contributors | GPL v2 with Classpath Exception | https://openjdk.org |

Full license texts: LGPL at https://www.gnu.org/licenses/ ;
Apache 2.0 at https://www.apache.org/licenses/LICENSE-2.0 ;
OpenJDK at https://openjdk.org/legal/gplv2+ce.html

## Notice for the LGPL components

This software uses the Processing core library, G4P and grafica, which are licensed under the
GNU Lesser General Public License. They are used **unmodified**, as separate `.jar` files in the
`lib` folder of the application. You are free to replace them with another compatible version
of the same library. The source code of each library is available at the links above.

The Processing and Java names are trademarks of their respective owners. This software is not
affiliated with or endorsed by them.